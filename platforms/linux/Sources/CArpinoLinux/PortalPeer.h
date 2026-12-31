#ifndef ARPINO_PORTAL_PEER_H
#define ARPINO_PORTAL_PEER_H
#include "arpino_linux.h"

typedef struct PortalShortcut PortalShortcut;
PortalShortcut *shortcut_open(const char *preferred);
int shortcut_poll_info(PortalShortcut *, int *, int *, uint64_t *);
int shortcut_process(PortalShortcut *, const char **);
void shortcut_close(PortalShortcut *);

typedef struct PortalShare PortalShare;
PortalShare *share_open(void);
int share_poll_info(PortalShare *, int *, int *, uint64_t *);
int share_process(PortalShare *, ArpinoCastSource *, int *, uint32_t *, uint64_t *);
void share_close(PortalShare *);
#endif
