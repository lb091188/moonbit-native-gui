// 工具侧进程原语（proc.mbt 的 C 端）。只用标准头：POSIX 走 fork/execvp +
// setpgid 成组；Windows 走 CreateProcessW。不解析引号——argv 由 MoonBit 侧拼成
// `\0` 分隔的 blob。

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>

static int32_t mngpr_err = 0;

int32_t mngpr_last_errno(void) { return mngpr_err; }

#if defined(_WIN32)

#include <windows.h>
#include <wchar.h>

static wchar_t *mngpr_wide(const char *s) {
  if (s == NULL) {
    return NULL;
  }
  int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, NULL, 0);
  if (n <= 0) {
    return NULL;
  }
  wchar_t *w = (wchar_t *)calloc((size_t)n, sizeof(wchar_t));
  MultiByteToWideChar(CP_UTF8, 0, s, -1, w, n);
  return w;
}

// blob → 一条命令行：各参数按 Windows 规则加引号（内嵌引号转义）。
// blob → 一条命令行：参数按空白分隔加双引号（内嵌引号不转义——工具侧参数
// 来自本进程命令行，不含引号的约定记在包注释）。
static wchar_t *mngpr_cmdline(const char *file, const char *blob, int32_t len) {
  const size_t cap = 16384;
  wchar_t *out = (wchar_t *)calloc(cap, sizeof(wchar_t));
  if (out == NULL) {
    return NULL;
  }
  wchar_t *wf = mngpr_wide(file);
  if (wf == NULL) {
    free(out);
    return NULL;
  }
  size_t used = wcslen(wf);
  wcscpy(out, wf);
  free(wf);
  int32_t i = 0;
  while (i < len) {
    int32_t seg0 = i;
    while (i < len && blob[i] != '\0') {
      i++;
    }
    if (i > seg0) {
      char *seg = (char *)malloc((size_t)(i - seg0) + 1);
      if (seg != NULL) {
        memcpy(seg, blob + seg0, (size_t)(i - seg0));
        seg[i - seg0] = '\0';
        wchar_t *w = mngpr_wide(seg);
        free(seg);
        if (w != NULL) {
          size_t wl = wcslen(w);
          if (used + wl + 4 < cap) {
            out[used++] = L' ';
            out[used++] = L'"';
            wcscpy(out + used, w);
            used += wl;
            out[used++] = L'"';
            out[used] = 0;
          }
          free(w);
        }
      }
    }
    i++;
  }
  return out;
}

int32_t mngpr_run_wait(const char *file, const char *blob, int32_t len,
                       const char *env_blob, int32_t env_len,
                       int32_t timeout_ms) {
  wchar_t *cmd = mngpr_cmdline(file, blob, len);
  if (cmd == NULL) {
    mngpr_err = (int32_t)GetLastError();
    return -1;
  }
  STARTUPINFOW si;
  PROCESS_INFORMATION pi;
  memset(&si, 0, sizeof(si));
  si.cb = sizeof(si);
  memset(&pi, 0, sizeof(pi));
  char *envblock = mngpr_env_block(env_blob, env_len);
  if (!CreateProcessW(NULL, cmd, NULL, NULL, TRUE, CREATE_NEW_PROCESS_GROUP,
                      envblock, NULL, &si, &pi)) {
    mngpr_err = (int32_t)GetLastError();
    free(cmd);
    if (envblock != NULL) {
      free(envblock);
    }
    return -1;
  }
  free(cmd);
  if (envblock != NULL) {
    free(envblock);
  }
  DWORD w = WaitForSingleObject(pi.hProcess, (DWORD)timeout_ms);
  if (w == WAIT_TIMEOUT) {
    TerminateProcess(pi.hProcess, 1);
    WaitForSingleObject(pi.hProcess, 5000);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return -2;
  }
  DWORD code = 0;
  GetExitCodeProcess(pi.hProcess, &code);
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  return (int32_t)code;
}

// 环境注入：当前环境块 + 覆盖项（KEY=VALUE，UTF-8 blob）→ CreateProcessW 的
// 环境块（条目 \0 分隔、双 \0 结尾）。无注入项返回 NULL（= 继承）。
// **块按 ANSI 布局构造**：CreateProcessW 对环境块按内容自判宽窄（看第二字节
// 是否为 0），实测 Win10 19044 上宽字符块一律被拒（ERROR_INVALID_PARAMETER=87，
// cmd/notepad 同样复现，BOM 前缀不救），ANSI 块正常收。当前环境取
// GetEnvironmentStringsA，注入值经 UTF-8 → ACP 转换——注入项（MNG_INSPECT
// 一类开关与 ASCII app-id）在 ANSI 下无损；值含 ACP 外字符时会失真，
// 工具侧注入约定 ASCII。
static char *mngpr_env_block(const char *env_blob, int32_t env_len) {
  if (env_blob == NULL || env_len <= 0) {
    return NULL;
  }
  // 解析注入项（KEY/VALUE 拷进有限缓冲，键名按 ASCII 处理）
  #define MNGPR_ENV_MAX 64
  char keys[MNGPR_ENV_MAX][128];
  char vals[MNGPR_ENV_MAX][1024];
  int32_t n = 0;
  int32_t i = 0;
  while (i < env_len && n < MNGPR_ENV_MAX) {
    int32_t s0 = i;
    while (i < env_len && env_blob[i] != '\0') {
      i++;
    }
    if (i > s0) {
      char kv[1200];
      size_t klen = (size_t)(i - s0);
      if (klen >= sizeof(kv)) { klen = sizeof(kv) - 1; }
      memcpy(kv, env_blob + s0, klen);
      kv[klen] = '\0';
      char *eq = strchr(kv, '=');
      if (eq != NULL && eq != kv) {
        *eq = '\0';
        wchar_t *wk = mngpr_wide(kv);
        wchar_t *wv = mngpr_wide(eq + 1);
        if (wk != NULL && wv != NULL) {
          WideCharToMultiByte(CP_ACP, 0, wk, -1, keys[n], (int)sizeof(keys[n]), NULL, NULL);
          WideCharToMultiByte(CP_ACP, 0, wv, -1, vals[n], (int)sizeof(vals[n]), NULL, NULL);
          n++;
        }
        if (wk) { free(wk); }
        if (wv) { free(wv); }
      }
    }
    i++;
  }
  if (n == 0) {
    return NULL;
  }
  // 取当前环境逐条照搬，同名键用注入值替换
  size_t cap = 4096;
  char *out = (char *)calloc(cap, 1);
  if (out == NULL) {
    return NULL;
  }
  size_t used = 0;
  char *cur = GetEnvironmentStringsA();
  if (cur != NULL) {
    char *p = cur;
    while (*p) {
      char *eq = strchr(p, '=');
      int replaced = 0;
      if (eq != NULL && eq != p) {
        for (int32_t k = 0; k < n; k++) {
          size_t kl = strlen(keys[k]);
          if ((size_t)(eq - p) == kl && strncmp(p, keys[k], kl) == 0) {
            replaced = 1;
            break;
          }
        }
      }
      if (!replaced) {
        size_t l = strlen(p);
        while (used + l + 2 >= cap) {
          cap *= 2;
          char *nxt = (char *)realloc(out, cap);
          if (nxt == NULL) { break; }
          out = nxt;
        }
        strcpy(out + used, p);
        used += l + 1;
      }
      p += strlen(p) + 1;
    }
    FreeEnvironmentStringsA(cur);
  }
  for (int32_t k = 0; k < n; k++) {
    size_t l = strlen(keys[k]) + 1 + strlen(vals[k]);
    while (used + l + 2 >= cap) {
      cap *= 2;
      char *nxt = (char *)realloc(out, cap);
      if (nxt == NULL) { break; }
      out = nxt;
    }
    sprintf(out + used, "%s=%s", keys[k], vals[k]);
    used += l + 1;
  }
  out[used] = 0;
  return out;
}

// spawn 共用：建进程（out_path 非空时 stdout/stderr 追加到该文件）。成功回 0
// 并填 *pi；失败回 -1 并置 mngpr_err。
// 句柄必须可继承：STARTF_USESTDHANDLES 交给子进程的句柄若不可继承，
// CreateProcess 照旧成功，子进程却拿着无效 stdout/stderr 静默丢输出
// （spawn 只回 pid，调用方无从发现）。NULL 的 lpSecurityAttributes 默认
// bInheritHandle=FALSE —— 这里必须显式给一份。
static int32_t mngpr_start(const char *file, const char *blob, int32_t len,
                           const char *out_path, const char *env_blob,
                           int32_t env_len, PROCESS_INFORMATION *pi) {
  wchar_t *cmd = mngpr_cmdline(file, blob, len);
  if (cmd == NULL) {
    mngpr_err = (int32_t)GetLastError();
    return -1;
  }
  char *envblock = mngpr_env_block(env_blob, env_len);
  STARTUPINFOW si;
  memset(&si, 0, sizeof(si));
  si.cb = sizeof(si);
  HANDLE hout = INVALID_HANDLE_VALUE;
  if (out_path != NULL && out_path[0] != '\0') {
    wchar_t *w = mngpr_wide(out_path);
    if (w != NULL) {
      SECURITY_ATTRIBUTES sa;
      sa.nLength = sizeof(sa);
      sa.lpSecurityDescriptor = NULL;
      sa.bInheritHandle = TRUE;
      hout = CreateFileW(w, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                         &sa, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
      free(w);
      if (hout != INVALID_HANDLE_VALUE) {
        si.dwFlags |= STARTF_USESTDHANDLES;
        si.hStdOutput = hout;
        si.hStdError = hout;
        si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
      }
    }
  }
  memset(pi, 0, sizeof(*pi));
  BOOL ok = CreateProcessW(NULL, cmd, NULL, NULL, TRUE, 0, envblock, NULL, &si, pi);
  mngpr_err = ok ? 0 : (int32_t)GetLastError();
  free(cmd);
  if (envblock != NULL) {
    free(envblock);
  }
  if (hout != INVALID_HANDLE_VALUE) {
    CloseHandle(hout);
  }
  return ok ? 0 : -1;
}

int32_t mngpr_spawn(const char *file, const char *blob, int32_t len,
                    const char *out_path, const char *env_blob,
                    int32_t env_len) {
  PROCESS_INFORMATION pi;
  if (mngpr_start(file, blob, len, out_path, env_blob, env_len, &pi) != 0) {
    return -1;
  }
  int32_t pid = (int32_t)pi.dwProcessId;
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  return pid;
}

int32_t mngpr_spawn_wait(const char *file, const char *blob, int32_t len,
                         const char *out_path, const char *env_blob,
                         int32_t env_len, int32_t timeout_ms) {
  PROCESS_INFORMATION pi;
  if (mngpr_start(file, blob, len, out_path, env_blob, env_len, &pi) != 0) {
    return -1;
  }
  DWORD w = WaitForSingleObject(pi.hProcess, (DWORD)timeout_ms);
  if (w == WAIT_TIMEOUT) {
    TerminateProcess(pi.hProcess, 1);
    WaitForSingleObject(pi.hProcess, 5000);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return -2;
  }
  DWORD code = 0;
  GetExitCodeProcess(pi.hProcess, &code);
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  return (int32_t)code;
}

int32_t mngpr_alive(int32_t pid) {
  if (pid <= 0) {
    return 0;
  }
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)pid);
  if (h == NULL) {
    return 0;
  }
  DWORD code = 0;
  int32_t rc = 0;
  if (GetExitCodeProcess(h, &code) && code == STILL_ACTIVE) {
    rc = 1;
  }
  CloseHandle(h);
  return rc;
}

int32_t mngpr_kill(int32_t pid) {
  if (pid <= 0) {
    return 0;
  }
  HANDLE h = OpenProcess(PROCESS_TERMINATE, FALSE, (DWORD)pid);
  if (h == NULL) {
    mngpr_err = (int32_t)GetLastError();
    return 0;
  }
  BOOL ok = TerminateProcess(h, 1);
  CloseHandle(h);
  mngpr_err = ok ? 0 : (int32_t)GetLastError();
  return ok ? 1 : 0;
}

void mngpr_watch(int32_t pid) {
  // Windows：控制台 Ctrl-C 广播给同控制台全部进程，子进程随 dev 一起收，无需看守
  (void)pid;
}

int32_t mngpr_ui_lang(void) {
  // 系统 UI 语言的主语言 ID（PRIMARYLANGID）；0x04 = 中文
  return (int32_t)PRIMARYLANGID(GetUserDefaultUILanguage());
}

void mngpr_sleep_ms(int32_t ms) {
  if (ms > 0) {
    Sleep((DWORD)ms);
  }
}

int32_t mngpr_read_stdin(char *out, int32_t cap) {
  if (out == NULL || cap <= 0) {
    return -1;
  }
  DWORD got = 0;
  HANDLE h = GetStdHandle(STD_INPUT_HANDLE);
  if (!ReadFile(h, out, (DWORD)cap, &got, NULL)) {
    mngpr_err = (int32_t)GetLastError();
    return -1;
  }
  return (int32_t)got;
}

int32_t mngpr_write_stdout(const char *data, int32_t len) {
  DWORD put = 0;
  HANDLE h = GetStdHandle(STD_OUTPUT_HANDLE);
  if (!WriteFile(h, data, (DWORD)len, &put, NULL)) {
    mngpr_err = (int32_t)GetLastError();
    return (int32_t)put;
  }
  return (int32_t)put;
}

// 本进程可执行文件全路径（argv[0] 可能只是敲进去的名字）。
int32_t mngpr_self_path(char *buf, int32_t cap) {
  DWORD n = GetModuleFileNameA(NULL, buf, (DWORD)cap);
  if (n <= 0 || n >= (DWORD)cap) {
    mngpr_err = (int32_t)GetLastError();
    return -1;
  }
  return (int32_t)n;
}

#else

#include <unistd.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <signal.h>
#include <fcntl.h>
#if defined(__APPLE__)
#include <mach-o/dyld.h>
#endif

// blob → argv（条目指向 blob 内部，不拷贝；空条目跳过）。
static char **mngpr_argv(const char *file, const char *blob, int32_t len, int32_t *argc) {
  int32_t n = 0;
  for (int32_t i = 0; i < len; i++) {
    if (blob[i] == '\0') {
      n++;
    }
  }
  char **v = (char **)calloc((size_t)n + 3, sizeof(char *));
  if (v == NULL) {
    *argc = 0;
    return NULL;
  }
  int32_t k = 1;
  v[0] = (char *)file;
  int32_t start = 0;
  for (int32_t i = 0; i < len; i++) {
    if (blob[i] == '\0') {
      if (i > start) {
        v[k++] = (char *)(blob + start);
      }
      start = i + 1;
    }
  }
  v[k] = NULL;
  *argc = k;
  return v;
}

int32_t mngpr_run_wait(const char *file, const char *blob, int32_t len,
                       const char *env_blob, int32_t env_len,
                       int32_t timeout_ms) {
  if (file == NULL || file[0] == '\0') {
    mngpr_err = EINVAL;
    return -1;
  }
  int32_t argc = 0;
  char **argv = mngpr_argv(file, blob, len, &argc);
  if (argv == NULL) {
    mngpr_err = ENOMEM;
    return -1;
  }
  // exec 失败要回传 errno：写端设 CLOEXEC，exec 成功即被关掉（父进程读到 EOF）。
  // 不能先 access() 预检——access 不查 PATH，裸命令名会被误判成不存在。
  int epipe[2];
  if (pipe(epipe) != 0) {
    mngpr_err = errno;
    free(argv);
    return -1;
  }
  (void)fcntl(epipe[1], F_SETFD, FD_CLOEXEC);
  pid_t pid = fork();
  if (pid < 0) {
    mngpr_err = errno;
    close(epipe[0]);
    close(epipe[1]);
    free(argv);
    return -1;
  }
  if (pid == 0) {
    setpgid(0, 0);
    close(epipe[0]);
    // 注入环境（KEY=VALUE\0 分隔；同名覆盖，其余继承）：拷进栈缓冲切键值，
    // 不动调用方的 blob
    if (env_blob != NULL && env_len > 0) {
      int32_t i = 0;
      while (i < env_len) {
        int32_t s0 = i;
        while (i < env_len && env_blob[i] != '\0') {
          i++;
        }
        if (i > s0) {
          char kv[1200];
          size_t klen = (size_t)(i - s0);
          if (klen >= sizeof(kv)) {
            klen = sizeof(kv) - 1;
          }
          memcpy(kv, env_blob + s0, klen);
          kv[klen] = '\0';
          char *eq = strchr(kv, '=');
          if (eq != NULL && eq != kv) {
            *eq = '\0';
            setenv(kv, eq + 1, 1);
          }
        }
        i++;
      }
    }
    execvp(file, argv);
    int e = errno;
    ssize_t wr = write(epipe[1], &e, sizeof(e));
    (void)wr;
    _exit(127);
  }
  close(epipe[1]);
  free(argv);
  int status = 0;
  int child_err = 0;
  ssize_t got;
  do {
    got = read(epipe[0], &child_err, sizeof(child_err));
  } while (got < 0 && errno == EINTR);
  close(epipe[0]);
  if (got == (ssize_t)sizeof(child_err)) {
    mngpr_err = child_err;
    waitpid(pid, &status, 0);
    return -1;
  }
  int waited = 0;
  while (1) {
    pid_t r = waitpid(pid, &status, WNOHANG);
    if (r == pid) {
      break;
    }
    if (timeout_ms > 0 && waited >= timeout_ms) {
      kill(-pid, SIGTERM);
      kill(pid, SIGTERM);
      int soft = 0;
      while (soft < 1000) {
        pid_t r2 = waitpid(pid, &status, WNOHANG);
        if (r2 == pid) {
          return -2;
        }
        usleep(20000);
        soft += 20;
      }
      kill(-pid, SIGKILL);
      kill(pid, SIGKILL);
      waitpid(pid, &status, 0);
      return -2;
    }
    usleep(20000);
    waited += 20;
  }
  if (WIFEXITED(status)) {
    return WEXITSTATUS(status);
  }
  if (WIFSIGNALED(status)) {
    return 128 + WTERMSIG(status);
  }
  return -1;
}

int32_t mngpr_spawn(const char *file, const char *blob, int32_t len,
                    const char *out_path, const char *env_blob,
                    int32_t env_len) {
  if (file == NULL || file[0] == '\0') {
    mngpr_err = EINVAL;
    return -1;
  }
  int32_t argc = 0;
  char **argv = mngpr_argv(file, blob, len, &argc);
  if (argv == NULL) {
    mngpr_err = ENOMEM;
    return -1;
  }
  pid_t pid = fork();
  if (pid < 0) {
    mngpr_err = errno;
    free(argv);
    return -1;
  }
  if (pid == 0) {
    setpgid(0, 0);
    // 注入环境（KEY=VALUE\0 分隔；同名覆盖，其余继承）：拷进栈缓冲切键值，
    // 不动调用方的 blob
    if (env_blob != NULL && env_len > 0) {
      int32_t i = 0;
      while (i < env_len) {
        int32_t s0 = i;
        while (i < env_len && env_blob[i] != '\0') {
          i++;
        }
        if (i > s0) {
          char kv[1200];
          size_t klen = (size_t)(i - s0);
          if (klen >= sizeof(kv)) {
            klen = sizeof(kv) - 1;
          }
          memcpy(kv, env_blob + s0, klen);
          kv[klen] = '\0';
          char *eq = strchr(kv, '=');
          if (eq != NULL && eq != kv) {
            *eq = '\0';
            setenv(kv, eq + 1, 1);
          }
        }
        i++;
      }
    }
    if (out_path != NULL && out_path[0] != '\0') {
      int fd = open(out_path, O_WRONLY | O_CREAT | O_APPEND, 0644);
      if (fd >= 0) {
        dup2(fd, 1);
        dup2(fd, 2);
        close(fd);
      }
    }
    execvp(file, argv);
    _exit(127);
  }
  free(argv);
  return (int32_t)pid;
}

int32_t mngpr_spawn_wait(const char *file, const char *blob, int32_t len,
                         const char *out_path, const char *env_blob,
                         int32_t env_len, int32_t timeout_ms) {
  int32_t pid = mngpr_spawn(file, blob, len, out_path, env_blob, env_len);
  if (pid <= 0) {
    return -1; // mngpr_spawn 已置 mngpr_err
  }
  int status = 0;
  int waited = 0;
  while (1) {
    pid_t r = waitpid((pid_t)pid, &status, WNOHANG);
    if (r == (pid_t)pid) {
      break;
    }
    if (timeout_ms > 0 && waited >= timeout_ms) {
      kill(-(pid_t)pid, SIGTERM);
      kill((pid_t)pid, SIGTERM);
      int soft = 0;
      while (soft < 1000) {
        pid_t r2 = waitpid((pid_t)pid, &status, WNOHANG);
        if (r2 == (pid_t)pid) {
          return -2;
        }
        usleep(20000);
        soft += 20;
      }
      kill(-(pid_t)pid, SIGKILL);
      kill((pid_t)pid, SIGKILL);
      waitpid((pid_t)pid, &status, 0);
      return -2;
    }
    usleep(20000);
    waited += 20;
  }
  if (WIFEXITED(status)) {
    return WEXITSTATUS(status);
  }
  if (WIFSIGNALED(status)) {
    return 128 + WTERMSIG(status);
  }
  return -1;
}

int32_t mngpr_alive(int32_t pid) {
  if (pid <= 0) {
    return 0;
  }
  int status = 0;
  pid_t r = waitpid((pid_t)pid, &status, WNOHANG);
  if (r == (pid_t)pid) {
    return 0; // 已退出（顺带收尸）
  }
  if (r == 0) {
    return 1;
  }
  // 不是本进程的子进程（ECHILD）：用 kill(0) 探活
  return kill((pid_t)pid, 0) == 0 ? 1 : 0;
}

int32_t mngpr_kill(int32_t pid) {
  if (pid <= 0) {
    return 0;
  }
  int a = kill(-(pid_t)pid, SIGTERM);
  int b = kill((pid_t)pid, SIGTERM);
  if (a != 0 && b != 0) {
    mngpr_err = errno;
    return 0;
  }
  return 1;
}

// 看守：dev 收到 SIGINT/SIGTERM 时把被看守的应用进程组一并带走，再按原信号退出。
// 应用 spawn 时 setpgid(0,0) 自立进程组，终端 Ctrl-C 只达 dev 的前台组，
// 没有这道看守应用会成孤儿。
static volatile int32_t mngpr_watch_pid = 0;

static void mngpr_watch_handler(int sig) {
  int32_t pid = mngpr_watch_pid;
  if (pid > 0) {
    kill(-(pid_t)pid, SIGTERM);
    kill((pid_t)pid, SIGTERM);
  }
  signal(sig, SIG_DFL);
  raise(sig);
}

void mngpr_watch(int32_t pid) {
  mngpr_watch_pid = pid;
  signal(SIGINT, mngpr_watch_handler);
  signal(SIGTERM, mngpr_watch_handler);
}

int32_t mngpr_ui_lang(void) {
  // POSIX 无系统级 UI 语言口（语言信号走 env），0 = 未知，调用方走缺省
  return 0;
}

void mngpr_sleep_ms(int32_t ms) {
  if (ms > 0) {
    usleep((useconds_t)ms * 1000);
  }
}

int32_t mngpr_read_stdin(char *out, int32_t cap) {
  if (out == NULL || cap <= 0) {
    return -1;
  }
  for (;;) {
    ssize_t n = read(0, out, (size_t)cap);
    if (n < 0 && errno == EINTR) {
      continue;
    }
    if (n < 0) {
      mngpr_err = errno;
      return -1;
    }
    return (int32_t)n;
  }
}

int32_t mngpr_write_stdout(const char *data, int32_t len) {
  int32_t off = 0;
  while (off < len) {
    ssize_t w = write(1, data + off, (size_t)(len - off));
    if (w < 0 && errno == EINTR) {
      continue;
    }
    if (w <= 0) {
      mngpr_err = errno;
      return off;
    }
    off += (int32_t)w;
  }
  return off;
}

// 本进程可执行文件全路径（argv[0] 是 shell 敲进去的名字，不带目录）。
// POSIX：Linux 走 /proc/self/exe，mac 走 _NSGetExecutablePath。
int32_t mngpr_self_path(char *buf, int32_t cap) {
#if defined(__APPLE__)
  uint32_t len = (uint32_t)cap;
  if (_NSGetExecutablePath(buf, &len) != 0) {
    mngpr_err = ENOMEM;
    return -1;
  }
  return (int32_t)strlen(buf);
#else
  ssize_t n = readlink("/proc/self/exe", buf, (size_t)(cap - 1));
  if (n < 0) {
    mngpr_err = errno;
    return -1;
  }
  buf[n] = '\0';
  return (int32_t)n;
#endif
}

#endif
