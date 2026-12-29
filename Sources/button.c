#include <poll.h>
#include <sane/sane.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
static int monitor(SANE_Handle h) {
  int scan = -1, loaded = -1;
  for (int i = 1;; i++) {
    const SANE_Option_Descriptor *o = sane_get_option_descriptor(h, i);
    if (!o)
      break;
    if (o->name && !strcmp(o->name, "page-loaded") &&
        SANE_OPTION_IS_ACTIVE(o->cap))
      loaded = i;
    if (o->name && !strcmp(o->name, "scan") && SANE_OPTION_IS_ACTIVE(o->cap)) {
      scan = i;
    }
  }
  if (scan < 0)
    return 3;
  struct pollfd stop = {.fd = STDIN_FILENO, .events = POLLIN};
  int armed = 0, last = -1;
  while (getppid() != 1) {
    SANE_Word active = 0;
    if (sane_control_option(h, scan, SANE_ACTION_GET_VALUE, &active, NULL) !=
        SANE_STATUS_GOOD)
      return 4;
    if (active && armed)
      return 10;
    if (!active)
      armed = 1;
    SANE_Word paper = 1;
    if (loaded >= 0 && sane_control_option(h, loaded, SANE_ACTION_GET_VALUE,
                                           &paper, NULL) != SANE_STATUS_GOOD)
      return 4;
    if (last != paper) {
      last = paper;
      puts(paper ? "ready" : "empty");
      fflush(stdout);
    }
    if (poll(&stop, 1, 140) != 0)
      break;
  }
  return 0;
}
int main(void) {
  SANE_Handle h;
  const SANE_Device **devices;
  int rc = 2;
  if (sane_init(NULL, NULL) != SANE_STATUS_GOOD)
    return 1;
  if (sane_get_devices(&devices, SANE_TRUE) == SANE_STATUS_GOOD && devices[0] &&
      sane_open(devices[0]->name, &h) == SANE_STATUS_GOOD) {
    rc = monitor(h);
    sane_close(h);
  }
  sane_exit();
  return rc;
}
