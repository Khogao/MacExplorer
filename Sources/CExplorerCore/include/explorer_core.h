#ifndef EXPLORER_CORE_H
#define EXPLORER_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

void explorer_core_free_string(char *ptr);
char *explorer_core_scan_storage(const char *root_path, const void *cancel_token);
char *explorer_core_find_duplicates(const char *root_path, uint64_t min_bytes, uint32_t max_groups, const void *cancel_token);
char *explorer_core_content_search(const char *root_path, const char *query, uint32_t max_hits, const void *cancel_token);
char *explorer_core_ebook_preview(const char *path, uint32_t max_chars);
void *explorer_core_cancel_token_new(void);
void explorer_core_cancel_token_cancel(void *token);
void explorer_core_cancel_token_free(void *token);
char *explorer_core_search_dir(const char *root_path, const char *tokens, const char *exts_csv, uint32_t max_results, const void *cancel_token);
char *explorer_core_extract_clean(const char *archive_path, const char *dest_dir);
char *explorer_core_parse_file_type_query(const char *query);
char *explorer_core_generate_m3u8(const char *items_json);
char *explorer_core_generate_html_list(const char *title, const char *query, const char *base_dir, const char *items_json);
char *explorer_core_thumb_pack_get(const char *cache_dir, const char *path_str, int64_t mtime_secs, uint64_t size);
uint8_t explorer_core_thumb_pack_put(const char *cache_dir, const char *path_str, int64_t mtime_secs, uint64_t size, const uint8_t *data_ptr, uint32_t data_len);

#ifdef __cplusplus
}
#endif

#endif // EXPLORER_CORE_H
