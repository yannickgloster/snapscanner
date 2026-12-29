// ScanSnapper iX500 transport. Adapted from elte0/ScanSnack (MIT, bundled
// license).
#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
typedef unsigned char byte;
static byte mac[6], discovery[2048], reply[0x300000 + 64];
static struct sockaddr_in peer, local;
static int channel = -1;
static void fail(const char *s) {
  fprintf(stderr, "%s\n", s);
  exit(2);
}
static void put32(byte *b, uint32_t x) {
  x = htonl(x);
  memcpy(b, &x, 4);
}
static void put16(byte *b, int x) {
  uint16_t y = htons(x);
  memcpy(b, &y, 2);
}
static uint32_t u32(byte *b) {
  uint32_t x;
  memcpy(&x, b, 4);
  return ntohl(x);
}
static void timeout(int fd, int sec) {
  struct timeval t = {sec, 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, sizeof t);
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &t, sizeof t);
}
static int udp(int port) {
  int s = socket(AF_INET, SOCK_DGRAM, 0), one = 1;
  struct sockaddr_in a = {
      .sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons(port)};
  if (s < 0 || bind(s, (void *)&a, sizeof a))
    fail("Wi-Fi port busy. Quit other scanner apps.");
  setsockopt(s, SOL_SOCKET, SO_BROADCAST, &one, sizeof one);
  return s;
}
static void probe(int fd, int heartbeat) {
  byte p[32] = {0};
  struct sockaddr_in a;
  socklen_t n = sizeof a;
  getsockname(fd, (void *)&a, &n);
  memcpy(p, "VENS", 4);
  put32(p + 4, heartbeat);
  memcpy(p + 8, &local.sin_addr, 4);
  memcpy(p + 12, mac, 6);
  memcpy(p + 22, &a.sin_port, 2);
  put16(p + 24, heartbeat ? 4096 : 16);
  if (sendto(fd, p, 32, 0, (void *)&peer, sizeof peer) != 32)
    fail("Allow local network access and check Wi-Fi.");
}
static void discover(const char *ip, int search) {
  peer.sin_len = sizeof peer;
  peer.sin_family = AF_INET;
  peer.sin_port = htons(52217);
  if (inet_pton(AF_INET, ip, &peer.sin_addr) != 1)
    fail("Enter an IPv4 address.");
  if (search && peer.sin_addr.s_addr == INADDR_BROADCAST) {
    struct ifaddrs *head = NULL;
    if (!getifaddrs(&head)) {
      for (struct ifaddrs *a = head; a; a = a->ifa_next)
        if (a->ifa_addr && a->ifa_addr->sa_family == AF_INET &&
            a->ifa_broadaddr && (a->ifa_flags & IFF_UP) &&
            (a->ifa_flags & IFF_BROADCAST) && !strncmp(a->ifa_name, "en", 2)) {
          peer.sin_addr = ((struct sockaddr_in *)a->ifa_broadaddr)->sin_addr;
          break;
        }
      freeifaddrs(head);
    }
  }
  int fd = udp(0), s = udp(0);
  socklen_t n = sizeof local;
  if (connect(s, (void *)&peer, sizeof peer) ||
      getsockname(s, (void *)&local, &n))
    fail("No local network route.");
  close(s);
  struct ifaddrs *all = NULL;
  char iface[64] = {0};
  if (getifaddrs(&all))
    fail("No network interface.");
  for (struct ifaddrs *a = all; a; a = a->ifa_next)
    if (a->ifa_addr && a->ifa_addr->sa_family == AF_INET &&
        ((struct sockaddr_in *)a->ifa_addr)->sin_addr.s_addr ==
            local.sin_addr.s_addr)
      strlcpy(iface, a->ifa_name, sizeof iface);
  for (struct ifaddrs *a = all; a; a = a->ifa_next)
    if (a->ifa_addr && a->ifa_addr->sa_family == AF_LINK &&
        !strcmp(iface, a->ifa_name)) {
      struct sockaddr_dl *link = (void *)a->ifa_addr;
      if (link->sdl_alen == 6)
        memcpy(mac, LLADDR(link), 6);
    }
  freeifaddrs(all);
  int found = 0;
  for (int round = 0; round < 2; round++) {
    probe(fd, 0);
    for (int i = 0; i < 20; i++) {
      struct pollfd p = {fd, POLLIN, 0};
      if (poll(&p, 1, 900) <= 0)
        break;
      struct sockaddr_in from;
      socklen_t len = sizeof from;
      ssize_t r =
          recvfrom(fd, discovery, sizeof discovery, 0, (void *)&from, &len);
      if (r < 132 || memcmp(discovery, "VENS", 4) ||
          memcmp(discovery + 16, &from.sin_addr, 4) ||
          !memmem(discovery + 104, 16, "iX500", 5))
        continue;
      if (search) {
        printf("%s\n", inet_ntoa(from.sin_addr));
        found = 1;
        continue;
      }
      if (from.sin_addr.s_addr == peer.sin_addr.s_addr) {
        close(fd);
        return;
      }
    }
  }
  close(fd);
  if (search && found)
    exit(0);
  fail("No iX500 reply. Check Wi-Fi, Local Network permission and the scanner "
       "address.");
}
static void receive(int fd, byte *ptr, size_t count) {
  while (count) {
    ssize_t got = recv(fd, ptr, count, 0);
    if (got <= 0)
      fail("Wi-Fi connection interrupted.");
    ptr += got;
    count -= got;
  }
}
static int frame(int fd) {
  receive(fd, reply, 16);
  uint32_t n = u32(reply);
  if (n < 16 || n > sizeof reply || memcmp(reply + 4, "VENS", 4))
    fail("Invalid scanner response.");
  receive(fd, reply + 16, n - 16);
  return n;
}
static int connectTo(int port) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in a = peer;
  a.sin_port = htons(port);
  timeout(fd, 4);
  if (connect(fd, (void *)&a, sizeof a) || frame(fd) != 16)
    fail("Scanner unavailable. Close other scanning apps.");
  return fd;
}
static int sendFrame(int fd, int cmd, byte *data, int size) {
  byte packet[256] = {0};
  if (size < 0 || size > 224)
    fail("Invalid command.");
  put32(packet, size + 32);
  memcpy(packet + 4, "VENS", 4);
  put32(packet + 8, cmd);
  memcpy(packet + 16, mac, 6);
  memcpy(packet + 32, data, size);
  for (int i = 0; i < size + 32;) {
    ssize_t n = send(fd, packet + i, size + 32 - i, 0);
    if (n <= 0)
      fail("Wi-Fi write failed.");
    i += n;
  }
  return frame(fd);
}
static void loginScanner(void) {
  char pw[32] = {0};
  if (!fgets(pw, sizeof pw, stdin))
    fail("Enter the scanner password.");
  pw[strcspn(pw, "\r\n")] = 0;
  if (!*pw) {
    size_t len = strnlen((char *)discovery + 40, 64);
    while (len && discovery[39 + len] == ' ')
      len--;
    if (len < 4 || memcmp(discovery + 40, "iX500-", 6))
      fail("Enter your scanner password.");
    memcpy(pw, discovery + 40 + len - 4, 4);
    pw[4] = 0;
    if (strspn(pw, "0123456789") != 4)
      fail("Enter your scanner password.");
  }
  size_t n = strlen(pw);
  if (!n || n > 16)
    fail("Enter the scanner password (1–16 characters).");
  byte body[96] = {0};
  memcpy(body, discovery + 8, 2);
  body[2] = 30;
  body[11] = 1;
  memcpy(body + 12, &local.sin_addr, 4);
  put32(body + 16, 55265);
  for (size_t i = 0; i < n; i++) {
    if ((unsigned char)pw[i] > 127)
      fail("Use the scanner’s ASCII password.");
    snprintf((char *)body + 20 + i * 3, 4, "%03d",
             "pFusCANsNapFiPfu"[i] + pw[i] + 11);
  }
  time_t now = time(NULL);
  struct tm t;
  localtime_r(&now, &t);
  put16(body + 68, t.tm_year + 1900);
  body[70] = t.tm_mon + 1;
  body[71] = t.tm_mday;
  body[72] = t.tm_hour;
  body[73] = t.tm_min;
  body[74] = t.tm_sec;
  memcpy(body + 76, discovery + 124, 8);
  if (!memcmp(body + 76, (byte[8]){0}, 8))
    fail("Set up this iX500 in ScanSnap Home over USB first.");
  if (body[1] > 3)
    put32(body + 84, -t.tm_gmtoff);
  int fd = connectTo(53219);
  if (sendFrame(fd, 17, body, 96) < 20)
    fail("Incomplete registration.");
  close(fd);
  switch ((int32_t)u32(reply + 8)) {
  case 0:
    return;
  case -2:
  case -3:
    fprintf(stderr, "Check the scanner password.\n");
    exit(5);
  case -4:
    fail("Scanner busy. Unplug USB and quit other scanner apps.");
  case -7:
    fail("Complete Wi-Fi setup with ScanSnap Home over USB first.");
  default:
    fail("Scanner declined registration.");
  }
}
static int length;
static int scsi(byte *cdb, int n, int readSize, byte *out, int count) {
  byte body[128] = {0};
  put32(body, n);
  put32(body + 4, readSize);
  put32(body + 8, count);
  memcpy(body + 16, cdb, n);
  if (count)
    memcpy(body + 32, out, count);
  length = sendFrame(channel, 1, body, 32 + count) - 40;
  if (length < 0 || length > readSize)
    fail("Incomplete scan response.");
  return u32(reply + 12);
}
#define CMD(c, r) scsi(c, sizeof c, r, NULL, 0)
static int paper(void) {
  byte c[] = {0xc2, 0, 0, 0, 0, 0, 0, 0, 32, 0};
  if (CMD(c, 32) || length < 8)
    fail("Scanner status unavailable.");
  return !(reply[43] & 128);
}
static int sense(void) {
  byte c[] = {3, 0, 0, 0, 18, 0};
  if (CMD(c, 18) || length < 14)
    fail("Cannot read scanner status.");
  if ((reply[42] & 15) == 3 && reply[52] == 128 && reply[53] == 3)
    return 1;
  if (reply[42] & 64)
    return 2;
  return 0;
}
static void watch(int events) {
  int hb = udp(55264), last = -1;
  channel = connectTo(53218);
  for (int i = 0;; i++) {
    if (i % 50 < 3)
      probe(hb, 1);
    int state = paper();
    if (state != last) {
      puts(state ? "ready" : "empty");
      fflush(stdout);
      last = state;
    }
    struct pollfd f[] = {{0, POLLIN, 0}, {events, POLLIN, 0}};
    if (poll(f, 2, 500) < 0 || f[0].revents)
      exit(0);
    if (f[1].revents) {
      byte event[64];
      struct sockaddr_in from;
      socklen_t n = sizeof from;
      if (recvfrom(events, event, sizeof event, 0, (void *)&from, &n) == 48 &&
          from.sin_addr.s_addr == peer.sin_addr.s_addr &&
          !memcmp(event + 4, "VENS", 4)) {
        if (u32(event + 8) == 1 && state)
          exit(10);
        if (u32(event + 8) == 16)
          exit(2);
      }
    }
  }
}
static void image(int i, int keep) {
  byte c[] = {0x28, 0, 0, 2, 0, i % 2 ? 128 : 0, 48, 0, 0, 0, i & 255, 0};
  char path[64];
  snprintf(path, sizeof path, "wifi%06d.jpg", i);
  FILE *f = keep ? fopen("receiving.tmp", "wb") : NULL;
  if (keep && !f)
    fail("Cannot write scan.");
  int total = 0;
  for (int j = 0; j < 256; j++) {
    int status = CMD(c, 0x300000);
    if ((status && status != 2) || length < 2 || reply[40] != (i & 255) ||
        reply[41] != j)
      fail("Invalid page data.");
    total += length - 2;
    if (total > 67108864)
      fail("Page too large.");
    if (f && fwrite(reply + 42, 1, length - 2, f) != (size_t)length - 2)
      fail("Cannot save page.");
    if (status == 2) {
      if (sense() != 2)
        fail("Check the paper feed.");
      if (f && (fclose(f) || rename("receiving.tmp", path)))
        fail("Cannot save page.");
      return;
    }
  }
  fail("Page did not finish.");
}
static void scan(int dpi, int duplex, const char *size) {
  int w = 0x28d0, h = 0x44dc, automatic = 1;
  if (!strcmp(size, "A4")) {
    w = 0x26c1;
    h = 0x36d0;
    automatic = 0;
  }
  if (!strcmp(size, "Letter")) {
    w = 0x27d8;
    h = 0x3390;
    automatic = 0;
  }
  if (!strcmp(size, "Legal")) {
    w = 0x27d8;
    h = 0x41a0;
    automatic = 0;
  }
  byte window[32] = {0},
       mode[80] = {0,   3,   automatic, automatic, 208, 0,  193,
                   128, 128, 128,       128,       128, 128};
  put16(window, dpi);
  put16(window + 2, dpi);
  put32(window + 4, w);
  put32(window + 8, h);
  window[12] = 5;
  mode[10] = dpi == 300 ? 144 : 128;
  mode[13] = dpi == 600 ? 128 : 0;
  mode[31] = 48;
  mode[33] = 16;
  memcpy(mode + 34, window, 4);
  mode[38] = 5;
  mode[39] = 129;
  mode[40] = dpi < 300 ? 5 : dpi == 600 ? 10 : 0;
  memcpy(mode + 42, window + 4, 8);
  mode[50] = 4;
  byte reserve[] = {213, 0, 0, 0, 8, 8}, init[] = {216, 0, 0, 0, 0, 0},
       win[] = {233, 0, 0, 0, 0, 0, 0, 32, 0, 0}, set[] = {212, 0, 0, 0, 80, 0},
       feed[] = {224, 0, 0, 0, 0, 0}, release[] = {214, 0, 0, 0, 0, 0};
  channel = connectTo(53218);
  timeout(channel, 60);
  paper();
  if (scsi(reserve, 6, 8, (byte[8]){0}, 8) || CMD(init, 0) ||
      scsi(win, 10, 0, window, 32) || scsi(set, 6, 0, mode, 80))
    fail("Scanner rejected scan settings.");
  paper();
  sense();
  for (int i = 0;; i += 2) {
    int r = CMD(feed, 0);
    if (r == 2 && sense() == 1)
      break;
    if (r)
      fail("Check the feeder for a jam or double feed.");
    image(i, 1);
    image(i + 1, duplex);
    byte info[] = {40, 0, 128, 0, 0, 128, 0, 0, 32, 0, (i + 1) & 255, 0};
    if (CMD(info, 32))
      fail("Missing page info.");
    paper();
  }
  close(channel);
  channel = connectTo(53218);
  CMD(release, 0);
  close(channel);
}
int main(int argc, char **argv) {
  signal(SIGPIPE, SIG_IGN);
  setbuf(stdin, NULL);
  if (argc < 3)
    return 1;
  discover(argv[2], !strcmp(argv[1], "find"));
  if (!strcmp(argv[1], "info")) {
    printf("model: %.16s, state %u, paired ID present: %d, host active: %d, "
           "version %d\n",
           discovery + 104, u32(discovery + 36),
           memcmp(discovery + 124, (byte[8]){0}, 8) != 0,
           u32(discovery + 120) != 0, discovery[9]);
    return 0;
  }
  int events = udp(55265);
  loginScanner();
  if (!strcmp(argv[1], "watch"))
    watch(events);
  else if (argc == 6)
    scan(atoi(argv[3]), atoi(argv[4]), argv[5]);
  else {
    channel = connectTo(53218);
    puts(paper() ? "ready" : "empty");
  }
  return 0;
}
