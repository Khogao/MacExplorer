use std::collections::HashMap;
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};

const MAX_SEGMENTS: usize = 16;
const DEFAULT_SEGMENT_BYTES: u64 = 8 * 1024 * 1024; // 8 MiB per segment (128 MiB max)
const INDEX_MAGIC: &[u8; 8] = b"MEXPK01\0";
const INDEX_RECORD_LEN: usize = 24; // key_hash(8) + seg(1) + pad(3) + offset(8) + len(4)

#[derive(Clone, Copy, Debug)]
struct PackSlot {
    seg: u8,
    offset: u64,
    len: u32,
}

/// Segmented append-only thumbnail pack store (`thumbs-0.pack` .. `thumbs-15.pack`).
/// Eliminates tens of thousands of tiny thumbnail files on APFS/NTFS and AV scan overhead.
pub struct ThumbPackStore {
    dir: PathBuf,
    segment_limit: u64,
    active_seg: u8,
    active_len: u64,
    entries: HashMap<u64, PackSlot>,
}

impl ThumbPackStore {
    pub fn open(dir: PathBuf) -> Self {
        Self::open_with_limit(dir, DEFAULT_SEGMENT_BYTES)
    }

    pub fn open_with_limit(dir: PathBuf, segment_limit: u64) -> Self {
        let _ = fs::create_dir_all(&dir);
        let mut store = Self {
            dir,
            segment_limit: segment_limit.max(4096),
            active_seg: 0,
            active_len: 0,
            entries: HashMap::new(),
        };
        store.load_index();
        store.active_len = fs::metadata(store.pack_path(store.active_seg))
            .map(|m| m.len())
            .unwrap_or(0);
        store
    }

    fn pack_path(&self, seg: u8) -> PathBuf {
        self.dir.join(format!("thumbs-{seg}.pack"))
    }

    fn index_path(&self) -> PathBuf {
        self.dir.join("thumbs.index")
    }

    pub fn hash_key(path: &str, mtime_secs: i64, size: u64) -> u64 {
        let mut h: u64 = 0xcbf2_9ce4_8422_2325;
        for &b in path.as_bytes() {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
        for b in mtime_secs.to_le_bytes() {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
        for b in size.to_le_bytes() {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
        h
    }

    /// Fast content-prefix signature (`FileSig`, Arke/yazi-inspired) for deduplicating
    /// identical/copied/hardlinked files in `thumbs-*.pack`.
    /// Hashes `size`, `mtime_secs`, and up to 4 KiB from head + 4 KiB from tail.
    pub fn compute_file_sig(path: &Path, mtime_secs: i64, size: u64) -> Option<u64> {
        let mut f = File::open(path).ok()?;
        let mut h: u64 = 0x517c_c1b7_2722_0a95;
        // Domain tag so FileSig hashes never collide with path-based hash_key
        for &b in b"FSIG1" {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
        for b in size.to_le_bytes() {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
        for b in mtime_secs.to_le_bytes() {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
        let mut buf = [0u8; 4096];
        let n_head = f.read(&mut buf).ok()?;
        for &b in &buf[..n_head] {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
        if size > 4096 {
            let tail_pos = size.saturating_sub(4096);
            if f.seek(SeekFrom::Start(tail_pos)).is_ok() {
                let n_tail = f.read(&mut buf).unwrap_or(0);
                for &b in &buf[..n_tail] {
                    h ^= u64::from(b);
                    h = h.wrapping_mul(0x0100_0000_01b3);
                }
            }
        }
        Some(h)
    }

    pub fn get(&self, key_hash: u64) -> Option<Vec<u8>> {
        let slot = self.entries.get(&key_hash)?;
        self.read_slot(*slot)
    }

    /// Looks up by `key_hash` first; on miss, checks `sig_hash` and aliases `key_hash`
    /// to the deduplicated slot without writing duplicate bytes to the pack file.
    pub fn get_by_sig(&mut self, key_hash: u64, sig_hash: Option<u64>) -> Option<Vec<u8>> {
        if let Some(&slot) = self.entries.get(&key_hash) {
            return self.read_slot(slot);
        }
        let sig = sig_hash?;
        let slot = *self.entries.get(&sig)?;
        let data = self.read_slot(slot)?;
        self.entries.insert(key_hash, slot);
        Some(data)
    }

    fn read_slot(&self, slot: PackSlot) -> Option<Vec<u8>> {
        let mut f = File::open(self.pack_path(slot.seg)).ok()?;
        f.seek(SeekFrom::Start(slot.offset)).ok()?;
        let mut buf = vec![0u8; slot.len as usize];
        f.read_exact(&mut buf).ok()?;
        Some(buf)
    }

    pub fn put(&mut self, key_hash: u64, payload: &[u8]) -> bool {
        self.put_with_sig(key_hash, None, payload)
    }

    pub fn put_with_sig(&mut self, key_hash: u64, sig_hash: Option<u64>, payload: &[u8]) -> bool {
        if payload.is_empty() || payload.len() > 2 * 1024 * 1024 {
            return false;
        }
        if let Some(&existing) = sig_hash.and_then(|sig| self.entries.get(&sig)) {
            self.entries.insert(key_hash, existing);
            self.save_index();
            return true;
        }
        if self.active_len.saturating_add(payload.len() as u64) > self.segment_limit {
            self.active_seg = ((self.active_seg as usize + 1) % MAX_SEGMENTS) as u8;
            let next_seg = self.active_seg;
            self.entries.retain(|_, v| v.seg != next_seg);
            let _ = fs::remove_file(self.pack_path(next_seg));
            self.active_len = 0;
        }

        let Ok(mut f) = OpenOptions::new()
            .create(true)
            .append(true)
            .open(self.pack_path(self.active_seg))
        else {
            return false;
        };
        let offset = self.active_len;
        if f.write_all(payload).is_err() {
            return false;
        }
        let Ok(len) = u32::try_from(payload.len()) else {
            return false;
        };
        self.active_len = self.active_len.saturating_add(u64::from(len));
        let slot = PackSlot {
            seg: self.active_seg,
            offset,
            len,
        };
        self.entries.insert(key_hash, slot);
        if let Some(sig) = sig_hash {
            self.entries.insert(sig, slot);
        }
        self.save_index();
        true
    }

    fn load_index(&mut self) {
        let Ok(data) = fs::read(self.index_path()) else {
            return;
        };
        if data.len() < 12 || &data[..8] != INDEX_MAGIC {
            return;
        }
        self.active_seg = data[8].min((MAX_SEGMENTS - 1) as u8);
        let records = &data[12..];
        for chunk in records.as_chunks::<INDEX_RECORD_LEN>().0 {
            let key = u64::from_le_bytes(chunk[0..8].try_into().unwrap_or([0; 8]));
            let seg = chunk[8];
            let offset = u64::from_le_bytes(chunk[12..20].try_into().unwrap_or([0; 8]));
            let len = u32::from_le_bytes(chunk[20..24].try_into().unwrap_or([0; 4]));
            if (seg as usize) < MAX_SEGMENTS && len > 0 {
                self.entries.insert(key, PackSlot { seg, offset, len });
            }
        }
    }

    fn save_index(&self) {
        let mut out = Vec::with_capacity(12 + self.entries.len() * INDEX_RECORD_LEN);
        out.extend_from_slice(INDEX_MAGIC);
        out.push(self.active_seg);
        out.extend_from_slice(&[0u8; 3]);
        for (&key, slot) in &self.entries {
            out.extend_from_slice(&key.to_le_bytes());
            out.push(slot.seg);
            out.extend_from_slice(&[0u8; 3]);
            out.extend_from_slice(&slot.offset.to_le_bytes());
            out.extend_from_slice(&slot.len.to_le_bytes());
        }
        let tmp = self.dir.join("thumbs.index.tmp");
        if fs::write(&tmp, &out).is_ok() {
            let _ = fs::rename(&tmp, self.index_path());
        }
    }
}

static PACK_STORES: OnceLock<Mutex<HashMap<PathBuf, ThumbPackStore>>> = OnceLock::new();

pub fn with_pack_store<F, R>(dir: &Path, f: F) -> R
where
    F: FnOnce(&mut ThumbPackStore) -> R,
{
    let map = PACK_STORES.get_or_init(|| Mutex::new(HashMap::new()));
    let mut guard = map.lock().unwrap_or_else(|e| e.into_inner());
    let key = dir.to_path_buf();
    let store = guard
        .entry(key.clone())
        .or_insert_with(|| ThumbPackStore::open(key));
    f(store)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn thumb_pack_roundtrip_persists_and_rotates_segments() {
        let tmp = std::env::temp_dir().join(format!("macexplorer-thumb-pack-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        {
            let mut store = ThumbPackStore::open_with_limit(tmp.clone(), 4096);
            let k1 = ThumbPackStore::hash_key("/tmp/a.jpg", 100, 1234);
            let k2 = ThumbPackStore::hash_key("/tmp/b.jpg", 200, 5678);
            assert!(store.put(k1, &vec![0xAB; 3000]));
            assert!(store.put(k2, &vec![0xCD; 3000])); // triggers rotation to segment 1
            assert_eq!(store.get(k1).unwrap().len(), 3000);
            assert_eq!(store.get(k2).unwrap().len(), 3000);
        }

        // Reopen from disk index
        let reopened = ThumbPackStore::open_with_limit(tmp.clone(), 4096);
        let k2 = ThumbPackStore::hash_key("/tmp/b.jpg", 200, 5678);
        assert_eq!(reopened.get(k2).unwrap(), vec![0xCD; 3000]);
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn filesig_dedup_shares_single_pack_slot_for_identical_files() {
        let tmp = std::env::temp_dir().join(format!("macexplorer-filesig-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(&tmp).unwrap();

        let file_a = tmp.join("copy_a.bin");
        let file_b = tmp.join("copy_b.bin");
        let content = vec![0x5A; 8192];
        fs::write(&file_a, &content).unwrap();
        fs::write(&file_b, &content).unwrap();

        let sig_a = ThumbPackStore::compute_file_sig(&file_a, 100, 8192).unwrap();
        let sig_b = ThumbPackStore::compute_file_sig(&file_b, 100, 8192).unwrap();
        assert_eq!(sig_a, sig_b);

        let mut store = ThumbPackStore::open_with_limit(tmp.join("pack"), 65_536);
        let ka = ThumbPackStore::hash_key(&file_a.to_string_lossy(), 100, 8192);
        let kb = ThumbPackStore::hash_key(&file_b.to_string_lossy(), 100, 8192);
        let thumb_bytes = vec![0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0x03];
        assert!(store.put_with_sig(ka, Some(sig_a), &thumb_bytes));
        let len_after_first = store.active_len;

        // Second identical file hits via FileSig without writing duplicate bytes
        assert_eq!(store.get_by_sig(kb, Some(sig_b)), Some(thumb_bytes.clone()));
        assert_eq!(store.active_len, len_after_first);

        let _ = fs::remove_dir_all(&tmp);
    }
}
