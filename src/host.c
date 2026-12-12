// Native effects for Bend 2.0.41. No command execution or client-specific logic.
#include <dirent.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <limits.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#else
#include <dlfcn.h>
#endif

static bool digest256(const void *p, size_t len, char hex[65]) {
  unsigned char raw[32];
#ifdef __APPLE__
  if (!CC_SHA256(p, (CC_LONG)len, raw)) return false;
#else
  // The Bend linker has no -lcrypto flag. Resolve the system OpenSSL once.
  static unsigned char *(*hash)(const void *, size_t, unsigned char *);
  if (!hash) {
    void *lib = dlopen("libcrypto.so.3", RTLD_NOW | RTLD_LOCAL);
    if (!lib || !(hash = dlsym(lib, "SHA256"))) return false;
  }
  if (!hash(p, len, raw)) return false;
#endif
  for (int i = 0; i < 32; ++i) sprintf(hex + i * 2, "%02x", raw[i]);
  return true;
}

typedef struct {
  char *bytes;
  size_t len;
  mode_t mode;
  char sha[65];
} Image;

// Never read a pipe, device or final symlink as an installed file.
static bool snapshot(const char *path, size_t limit, Image *out) {
  int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
  if (fd < 0) return errno == ENOENT;
  struct stat st;
  bool ok = !fstat(fd, &st) && S_ISREG(st.st_mode) && (size_t)st.st_size <= limit;
  if (ok) {
    out->mode = st.st_mode & 0777;
    out->len = (size_t)st.st_size;
    out->bytes = malloc(out->len + 1);
    size_t n = 0;
    while (out->bytes && n < out->len) {
      ssize_t got = read(fd, out->bytes + n, out->len - n);
      if (got < 0 && errno == EINTR) continue;
      if (got <= 0) break;
      n += got;
    }
    ok = out->bytes && n == out->len && read(fd, out->bytes + n, 1) == 0
      && digest256(out->bytes, n, out->sha);
  }
  close(fd);
  return ok;
}

static bool publish(const char *path, Image next, const char *expected) {
  char tmp[PATH_MAX];
  if (snprintf(tmp, sizeof tmp, "%s.XXXXXX", path) >= (int)sizeof tmp) return false;
  if (!next.bytes) return unlink(path) == 0;
  int fd = mkstemp(tmp);
  if (fd < 0) return false;
  size_t n = 0;
  while (n < next.len) {
    ssize_t put = write(fd, next.bytes + n, next.len - n);
    if (put < 0 && errno == EINTR) continue;
    if (put <= 0) break;
    n += put;
  }
  bool ok = n == next.len && fchmod(fd, next.mode) == 0;
  ok = close(fd) == 0 && ok;
  if (ok && *expected) ok = rename(tmp, path) == 0;
  else if (ok) ok = link(tmp, path) == 0;
  if (!ok || !*expected) unlink(tmp);
  return ok;
}

// Keep old bytes in memory until the installer commits. An undo only applies
// while the current content still matches the bytes this process installed.
typedef struct Backup {
  Image old;
  char *path, expected[65];
  struct Backup *prev;
} Backup;
static Backup *journal;

static bool change(const char *op, const char *path, char *data, size_t len, const char *expected) {
  Image old = {0}, next = {0};
  bool ok = false;
  if (!strcmp(op, "undo")) {
    Backup *b = journal;
    if (!b || strcmp(path, b->path)) goto done;
    ok = snapshot(path, 64u << 20, &old) && !strcmp(b->expected, old.sha) && publish(path, b->old, old.sha);
    journal = b->prev;
    free(b->old.bytes); free(b->path); free(b);
    goto done;
  }
  if (!snapshot(path, 64u << 20, &old) || strcmp(old.sha, expected)) goto done;
  if (!strcmp(op, "put")) {
    next.bytes = data;
    next.len = len;
    next.mode = old.bytes ? old.mode : 0600;
    if (!digest256(data, len, next.sha)) goto done;
  } else if (!strcmp(op, "copy")) {
    if (!snapshot(data, 64u << 20, &next) || !next.bytes) goto done;
    next.mode = 0700;
  } else if (strcmp(op, "remove") || !old.bytes) goto done;
  Backup *b = calloc(1, sizeof *b);
  if (!b) goto done;
  b->path = strdup(path);
  if (!b->path || !publish(path, next, expected)) {
    free(b->path); free(b); goto done;
  }
  b->old = old;
  old.bytes = NULL;
  strcpy(b->expected, next.sha);
  b->prev = journal;
  journal = b;
  ok = true;
done:
  if (next.bytes != data) free(next.bytes);
  free(old.bytes);
  return ok;
}

static Term fs_run(Env e, Term *f, IoWork *w) {
  u64 a, b, n, d;
  char *op = io_cstr(e, f[0], &a), *path = io_cstr(e, f[1], &b);
  char *data = io_cstr(e, f[2], &n), *expected = io_cstr(e, f[3], &d);
  char buf[PATH_MAX] = {0};
  const char *out = "";
  Image img = {0};
  struct stat st;
  int rc = -1;
  if (io_nul(path, b) || io_nul(op, a) || io_nul(expected, d)) goto end;
  if (!strcmp(op, "sha")) {
    if (digest256(data, n, buf)) out = buf;
  } else if (!strcmp(op, "cwd")) {
    if (getcwd(buf, sizeof buf)) out = buf;
  } else if (!strcmp(op, "stdin")) {
    size_t max = strtoul(data, NULL, 10);
    if (max > (8u << 20)) goto end;
    img.bytes = malloc(max + 1);
    if (img.bytes) {
      img.len = fread(img.bytes, 1, max + 1, stdin);
      if (img.len <= max && !ferror(stdin)) out = img.bytes;
    }
  } else if (!strcmp(op, "kind")) {
    if (lstat(path, &st)) out = errno == ENOENT ? "missing" : "unsafe";
    else out = S_ISDIR(st.st_mode) ? "dir" : S_ISREG(st.st_mode) ? "file" : "unsafe";
  } else if (!strcmp(op, "mode") || !strcmp(op, "age")) {
    if (!lstat(path, &st) && S_ISREG(st.st_mode)) {
      if (!strcmp(op, "mode")) snprintf(buf, sizeof buf, "%o", st.st_mode & 0777);
      else {
        double seconds = difftime(time(NULL), st.st_mtime);
        snprintf(buf, sizeof buf, "%.0f", seconds > 0 ? seconds : 0);
      }
      out = buf;
    }
  } else if (!strcmp(op, "count")) {
    DIR *dir = opendir(path);
    if (dir) {
      unsigned count = 0;
      struct dirent *entry;
      errno = 0;
      while ((entry = readdir(dir)))
        if (strcmp(entry->d_name, ".") && strcmp(entry->d_name, "..")) ++count;
      if (!errno) { snprintf(buf, sizeof buf, "%u", count); out = buf; }
      closedir(dir);
    }
  } else if (!strcmp(op, "read") || !strcmp(op, "digest")) {
    size_t cap = *data ? strtoul(data, NULL, 10) : (1u << 20);
    bool raw = !strcmp(op, "read");
    if (snapshot(path, raw ? cap : 64u << 20, &img) && img.bytes)
      out = raw ? img.bytes : img.sha;
  } else if (!strcmp(op, "mkdir") || !strcmp(op, "private")) {
    rc = mkdir(path, 0700);
    if (rc && errno == EEXIST && !lstat(path, &st) && S_ISDIR(st.st_mode)) {
      if (strcmp(op, "private")) out = "exists";
      else if (!(st.st_mode & 0022) && st.st_uid == geteuid()) out = "ok";
    }
  } else if (!strcmp(op, "lock")) {
    int fd = open(path, O_NOFOLLOW | O_CREAT | O_RDWR | O_NONBLOCK, 0600);
    if (fd >= 0 && !fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_uid == geteuid())
      rc = flock(fd, LOCK_EX); // One event per process. Close on exit.
  } else if (!strcmp(op, "rmdir")) rc = rmdir(path);
  else if (!strcmp(op, "unlink")) rc = unlink(path);
  else if (!strcmp(op, "commit")) {
    while (journal) {
      Backup *bkp = journal;
      journal = bkp->prev;
      free(bkp->old.bytes); free(bkp->path); free(bkp);
    }
    rc = 0;
  } else if (!io_nul(data, n) && change(op, path, data, n, expected)) rc = 0;
end:
  if (!rc) out = "ok";
  Term result = io_str(e, out, out == img.bytes ? img.len : strlen(out));
  free(img.bytes); free(op); free(path); free(data); free(expected);
  return result;
}

static void __attribute__((constructor)) fs_use(void) {
  io_eff(CID(fs), fs_run);
}
