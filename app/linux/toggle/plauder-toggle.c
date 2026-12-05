// plauder-toggle: the global hotkey client (Super+R / Meta+R).
//
//   plauder-toggle [CMD]     CMD = toggle (default), start, stop, cancel,
//                            status, kick, ...
//
// Writes one line to the socket of the running service and waits for its
// one-line answer, so a command is never sent twice. Built by
// tool/install-linux.sh into ~/.local/bin/plauder-toggle (the shell script
// linux/plauder-toggle is the fallback without a C compiler).
//
// The service ignores a toggle less than 700 ms after the previous one (key
// autorepeat). Service not running: start it with systemctl and send the
// command when the socket is up, so the first press after a crash is not
// lost.
#include <errno.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int sock_path(char* buf, size_t n) {
  const char* own = getenv("PLAUDER_SOCKET");
  if (own && *own) return snprintf(buf, n, "%s", own) < (int)n ? 0 : -1;
  const char* run = getenv("XDG_RUNTIME_DIR");
  char fallback[64];
  if (!run || !*run) {
    snprintf(fallback, sizeof fallback, "/run/user/%u", (unsigned)getuid());
    run = fallback;
  }
  return snprintf(buf, n, "%s/plauder.sock", run) < (int)n ? 0 : -1;
}

// 0 = sent and answered, 1 = no service (connect failed), 2 = sent, no answer.
static int send_cmd(const char* path, const char* cmd, char* reply, size_t rn) {
  int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
  if (fd < 0) return 1;
  struct sockaddr_un a = {.sun_family = AF_UNIX};
  snprintf(a.sun_path, sizeof a.sun_path, "%s", path);
  if (connect(fd, (struct sockaddr*)&a, sizeof a) != 0) {
    close(fd);
    return 1;
  }
  char line[512];
  int len = snprintf(line, sizeof line, "%s\n", cmd);
  if (write(fd, line, len) != len) {
    close(fd);
    return 1;  // nothing reached the service
  }
  // From here the service has the command: never send it again.
  size_t got = 0;
  struct pollfd p = {.fd = fd, .events = POLLIN};
  while (got + 1 < rn && poll(&p, 1, 3000) > 0) {
    ssize_t r = read(fd, reply + got, rn - 1 - got);
    if (r <= 0) break;
    got += r;
    if (memchr(reply, '\n', got)) break;
  }
  reply[got] = '\0';
  char* nl = strchr(reply, '\n');
  if (nl) *nl = '\0';
  close(fd);
  return got > 0 ? 0 : 2;
}

static void run(char* const argv[]) {
  pid_t pid = fork();
  if (pid == 0) {
    execvp(argv[0], argv);
    _exit(127);
  }
  if (pid > 0) waitpid(pid, NULL, 0);
}

int main(int argc, char** argv) {
  const char* cmd = argc > 1 ? argv[1] : "toggle";
  char path[108], reply[256];
  if (sock_path(path, sizeof path) != 0) return 1;

  int r = send_cmd(path, cmd, reply, sizeof reply);
  if (r == 1) {
    // No service: start it, then wait up to 8 s for the socket.
    char* start[] = {"systemctl", "--user", "start", "--no-block",
                     "plauder.service", NULL};
    run(start);
    struct timespec step = {0, 25 * 1000 * 1000};
    for (int i = 0; i < 320 && r == 1; i++) {
      nanosleep(&step, NULL);
      r = send_cmd(path, cmd, reply, sizeof reply);
    }
  }
  if (r == 1) {
    char* note[] = {"notify-send", "-a", "Plauder", "Plauder",
                    "Dienst startet nicht: journalctl --user -u plauder", NULL};
    run(note);
    return 1;
  }
  if (isatty(STDOUT_FILENO) || getenv("PLAUDER_VERBOSE")) puts(reply);
  return 0;
}
