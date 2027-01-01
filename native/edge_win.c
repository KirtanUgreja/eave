// The Windows half of Eave: only what Blood cannot reach by itself. It answers the same calls as edge_mac.m.
// A hidden window on the interface's own thread receives the touchpad's raw reports, so nothing polls and no
// lock is needed: what arrives goes through a small ring, and the Blood loop empties it after each turn.
// Two things have a thread of their own, because Windows may take long to answer: brightness, and the
// window for choosing an app.
#define COBJMACROS
#include <windows.h>
#include <windowsx.h>
#include <dwmapi.h>
#include <hidsdi.h>
#include <hidpi.h>
#include <math.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wbemidl.h>
#include <wtsapi32.h>

#pragma comment(lib, "advapi32")
#pragma comment(lib, "dwmapi")
#pragma comment(lib, "gdi32")
#pragma comment(lib, "hid")
#pragma comment(lib, "ole32")
#pragma comment(lib, "oleaut32")
#pragma comment(lib, "shell32")
#pragma comment(lib, "user32")
#pragma comment(lib, "uuid")
#pragma comment(lib, "version")
#pragma comment(lib, "wbemuuid")
#pragma comment(lib, "wtsapi32")

#define COUNT(a) (sizeof(a) / sizeof *(a))

enum { EV_FRAME = 1, EV_MENU = 2, EV_PICKED = 3, EV_LOOK = 4, EV_FOCUS = 5 };

// Mirrors `eave.sys.Event`.
typedef struct {
    uint32_t kind;
    uint32_t fingers;
    uint32_t touch;
    uint32_t mods;
    float x, y;
    float key_ago, move_ago;
    double t;
} EgEvent;

static HWND g_wnd;  // hidden; everything Windows has to tell arrives here
#define WND_CLASS L"io.github.kirtanugreja.eave"
enum { MSG_TRAY = WM_APP + 1, MSG_PICKED, MSG_SHOW, MSG_TEST_TOUCH };
enum { TIMER_WATCHDOG = 1, TIMER_DEVICES = 2 };

// ---- event ring -------------------------------------------------------------------------------

#define RING 256u
static EgEvent g_ring[RING];
static uint32_t g_head, g_tail;

static void push(EgEvent e) {
    if (g_tail - g_head == RING) g_head++;  // drop the oldest
    g_ring[g_tail++ % RING] = e;
}

uint32_t eg_next(EgEvent *out) {
    if (g_head == g_tail) return 0;
    *out = g_ring[g_head++ % RING];
    return 1;
}

uint32_t eg_waiting(void) { return g_head != g_tail; }
void eg_drain(void) {}

static double now_s(void) {
    static LARGE_INTEGER per;
    LARGE_INTEGER t;
    if (!per.QuadPart) QueryPerformanceFrequency(&per);
    QueryPerformanceCounter(&t);
    return (double)t.QuadPart / (double)per.QuadPart;
}

// ---- holding the pointer ------------------------------------------------------------------------

static bool g_hold;

static void release_pointer(void) {
    if (!g_hold) return;
    g_hold = false;
    ClipCursor(NULL);
}

// Shuts the pointer in a space one pixel wide. Windows opens it again by itself if this app ends.
void eg_hold(uint32_t on, float x, float y) {
    if (!on) { release_pointer(); return; }
    RECT r = {(LONG)x, (LONG)y, (LONG)x + 1, (LONG)y + 1};
    g_hold = true;
    SetCursorPos(r.left, r.top);
    ClipCursor(&r);
}

void eg_pointer(float *x, float *y) {
    POINT p = {0, 0};
    GetCursorPos(&p);
    *x = (float)p.x; *y = (float)p.y;
}

// ---- touches --------------------------------------------------------------------------------------

// Band widths, left/right/top/bottom, as a share of the touchpad; 0 turns one off.
static float g_band[4];
// Bit per corner in use: top left, top right, bottom left, bottom right.
static uint32_t g_corners;
static float g_corner_w, g_corner_h;
static bool g_live, g_focus;  // the Edges page is open; this app is in front
static bool g_locked;
static double g_last_frame, g_last_key = -100, g_last_move = -100, g_last_press = -100;

// A finger as the touchpad reports it: shares of its surface, with (0, 0) at the bottom left.
// `sure` is the touchpad's own word that it is a finger and not a palm.
typedef struct { uint32_t id; bool down, sure; float x, y; } Contact;

// The touch in progress. `sending` from an edge until the lift; `muted` once more fingers join.
static struct { HANDLE dev; uint32_t id; bool down, sending, muted, wide; float key_ago, move_ago; double sent; } st;

static bool showing(void) { return g_live && g_focus; }

static bool in_corner(float x, float y) {
    if ((x > g_corner_w && x < 1 - g_corner_w) || (y > g_corner_h && y < 1 - g_corner_h)) return false;
    return g_corners >> ((x > 0.5f ? 1 : 0) + (y < 0.5f ? 2 : 0)) & 1;
}

static bool in_band(float x, float y) {
    return in_corner(x, y) || x < g_band[0] || x > 1 - g_band[1] || y > 1 - g_band[2] || y < g_band[3];
}

// Ends a touch whose lift will never arrive, without committing it.
static void cancel_touch(void) {
    bool tell = st.sending;
    st.down = st.sending = false;
    if (!tell) return;
    push((EgEvent){.kind = EV_FRAME, .fingers = 2});
    push((EgEvent){.kind = EV_FRAME});
}

static uint32_t mods_now(void) {
    #define DOWN(k) (GetAsyncKeyState(k) < 0)
    return (DOWN(VK_SHIFT) ? 1u : 0) | (DOWN(VK_CONTROL) ? 2u : 0) | (DOWN(VK_MENU) ? 4u : 0) |
           (DOWN(VK_LWIN) || DOWN(VK_RWIN) ? 8u : 0);
    #undef DOWN
}

// All the fingers on the touchpad at one moment.
static void on_frame(HANDLE dev, const Contact *c, uint32_t n) {
    uint32_t down = 0;
    bool palm = false;
    const Contact *f = NULL, *same = NULL;
    for (uint32_t i = 0; i < n; i++) {
        if (!c[i].down) continue;
        if (!c[i].sure) { palm = true; continue; }
        down++;
        if (!f) f = &c[i];
        if (c[i].id == st.id) same = &c[i];
    }
    // A finger that turned out to be a palm ends its slide like a second finger would, not like a lift.
    if (!down && palm) {
        if (st.sending && !st.muted) { st.muted = true; push((EgEvent){.kind = EV_FRAME, .fingers = 2, .touch = st.id}); }
        return;
    }
    if (st.down && st.dev != dev && !down) return;
    double now = now_s();
    g_last_frame = now;
    EgEvent e = {.kind = EV_FRAME, .fingers = down, .t = now};
    bool send = false;
    if (!down) {
        send = st.sending;  // always told, or the app would take the next touch for this one
        st.down = st.sending = false;
        e.move_ago = (float)(now - g_last_press);  // pressed in?
    } else {
        if (!st.down || st.dev != dev) {
            bool edge = in_band(f->x, f->y);
            st.down = true;
            st.dev = dev;
            st.id = f->id;
            st.muted = false;
            st.wide = !edge;
            st.sent = 0;
            st.sending = (edge || showing()) && !g_locked;
            st.key_ago = (float)(now - g_last_key);
            st.move_ago = (float)(now - g_last_move);
            if (st.sending && edge && g_wnd) SetTimer(g_wnd, TIMER_WATCHDOG, 200, NULL);
            same = f;
        }
        if (st.wide) g_last_move = now;  // ordinary pointing
        // Another finger, or one that took the first one's place, makes it something else.
        if (!same) { same = f; if (down < 2) e.fingers = 2; }
        send = st.sending && !st.muted;
        if (e.fingers > 1) st.muted = true;
        // Only drawing the finger needs far fewer frames than following a slide.
        if (send && st.wide && e.fingers == 1) {
            send = showing() && now - st.sent >= 1.0 / 30;
            if (send) st.sent = now;
        }
        e.touch = st.id;
        e.x = same->x;
        e.y = same->y;
        e.key_ago = st.key_ago;
        e.move_ago = st.move_ago;
    }
    if (!send) return;
    e.mods = mods_now();
    push(e);
}

// Reports stop when a touchpad sleeps or unplugs: never leave the pointer shut in or a slide unfinished.
static void watchdog(void) {
    if (!st.sending || st.wide) { KillTimer(g_wnd, TIMER_WATCHDOG); return; }
    double quiet = now_s() - g_last_frame;
    if (quiet > 0.3) release_pointer();
    if (quiet > 1) { cancel_touch(); KillTimer(g_wnd, TIMER_WATCHDOG); }
}

// ---- the touchpad's reports -------------------------------------------------------------------------
//
// Every precision touchpad speaks the same language: see "Windows Precision Touchpad Collection" in
// Microsoft's documentation. One moment may take several reports, the first of which says how many fingers
// to expect.

enum { PAGE_DESKTOP = 0x01, PAGE_BUTTON = 0x09, PAGE_DIGITIZER = 0x0D };
enum { USE_X = 0x30, USE_Y = 0x31, USE_TOUCHPAD = 0x05, USE_TIP = 0x42, USE_SURE = 0x47, USE_ID = 0x51, USE_COUNT = 0x54 };
#define FINGERS 10u

typedef struct { USHORT link; LONG x0, x1, y0, y1; bool knows_palms; } Slot;
typedef struct { HANDLE dev; PHIDP_PREPARSED_DATA how; Slot slot[FINGERS]; uint32_t slots; bool ok; } Pad;
static Pad g_pads[4];
static uint32_t g_pads_next;
static struct { HANDLE dev; Contact c[FINGERS]; uint32_t have, want; } g_frame;

// Adds one report's fingers to the moment they belong to, and passes it on once it is whole.
// `count` is how many the moment has, or 0 in every report after its first.
static void on_report(HANDLE dev, const Contact *c, uint32_t n, uint32_t count) {
    if (count || g_frame.dev != dev) {
        g_frame.dev = dev;
        g_frame.have = 0;
        g_frame.want = count < FINGERS ? count : FINGERS;
    }
    for (uint32_t i = 0; i < n && g_frame.have < g_frame.want; i++) g_frame.c[g_frame.have++] = c[i];
    if (!g_frame.want || g_frame.have < g_frame.want) return;
    uint32_t whole = g_frame.have;
    g_frame.have = g_frame.want = 0;
    on_frame(dev, g_frame.c, whole);
}

static void forget_pads(void) {
    for (size_t i = 0; i < COUNT(g_pads); i++) { free(g_pads[i].how); g_pads[i] = (Pad){0}; }
    g_frame.have = g_frame.want = 0;
}

// Learns where a touchpad's reports keep each finger.
static bool study(Pad *p) {
    UINT size = 0;
    if (GetRawInputDeviceInfoW(p->dev, RIDI_PREPARSEDDATA, NULL, &size) != 0 || !size) return false;
    p->how = malloc(size);
    if (!p->how || GetRawInputDeviceInfoW(p->dev, RIDI_PREPARSEDDATA, p->how, &size) == (UINT)-1) return false;
    HIDP_CAPS caps;
    if (HidP_GetCaps(p->how, &caps) != HIDP_STATUS_SUCCESS || !caps.NumberInputValueCaps) return false;
    USHORT n = caps.NumberInputValueCaps, b = caps.NumberInputButtonCaps;
    HIDP_VALUE_CAPS *v = calloc(n, sizeof *v);
    HIDP_BUTTON_CAPS *k = calloc(b ? b : 1, sizeof *k);
    if (v && k && HidP_GetValueCaps(HidP_Input, v, &n, p->how) == HIDP_STATUS_SUCCESS) {
        if (!b || HidP_GetButtonCaps(HidP_Input, k, &b, p->how) != HIDP_STATUS_SUCCESS) b = 0;
        for (USHORT i = 0; i < n && p->slots < FINGERS; i++) {
            if (v[i].UsagePage != PAGE_DESKTOP || v[i].NotRange.Usage != USE_X || !v[i].LinkCollection) continue;
            Slot s = {.link = v[i].LinkCollection, .x0 = v[i].LogicalMin, .x1 = v[i].LogicalMax};
            for (USHORT j = 0; j < n; j++) {
                if (v[j].LinkCollection == s.link && v[j].UsagePage == PAGE_DESKTOP && v[j].NotRange.Usage == USE_Y) {
                    s.y0 = v[j].LogicalMin; s.y1 = v[j].LogicalMax;
                }
            }
            for (USHORT j = 0; j < b; j++) {
                if (k[j].LinkCollection != s.link || k[j].UsagePage != PAGE_DIGITIZER) continue;
                if (k[j].IsRange ? k[j].Range.UsageMin <= USE_SURE && k[j].Range.UsageMax >= USE_SURE : k[j].NotRange.Usage == USE_SURE) s.knows_palms = true;
            }
            if (s.x1 > s.x0 && s.y1 > s.y0) p->slot[p->slots++] = s;
        }
    }
    free(v);
    free(k);
    return p->slots > 0;
}

static Pad *pad_for(HANDLE dev) {
    for (size_t i = 0; i < COUNT(g_pads); i++) if (g_pads[i].dev == dev) return &g_pads[i];
    Pad *p = &g_pads[g_pads_next++ % COUNT(g_pads)];
    free(p->how);
    *p = (Pad){.dev = dev};
    p->ok = study(p);
    return p;
}

static float share(ULONG v, LONG lo, LONG hi) {
    float f = ((float)(LONG)v - (float)lo) / ((float)hi - (float)lo);
    return f < 0 ? 0 : f > 1 ? 1 : f;
}

static void read_report(Pad *p, BYTE *data, ULONG size) {
    Contact c[FINGERS];
    uint32_t n = 0;
    ULONG count = 0;
    HidP_GetUsageValue(HidP_Input, PAGE_DIGITIZER, 0, USE_COUNT, &count, p->how, (PCHAR)data, size);
    for (uint32_t i = 0; i < p->slots; i++) {
        const Slot *s = &p->slot[i];
        ULONG x, y, id;
        if (HidP_GetUsageValue(HidP_Input, PAGE_DESKTOP, s->link, USE_X, &x, p->how, (PCHAR)data, size) != HIDP_STATUS_SUCCESS ||
            HidP_GetUsageValue(HidP_Input, PAGE_DESKTOP, s->link, USE_Y, &y, p->how, (PCHAR)data, size) != HIDP_STATUS_SUCCESS ||
            HidP_GetUsageValue(HidP_Input, PAGE_DIGITIZER, s->link, USE_ID, &id, p->how, (PCHAR)data, size) != HIDP_STATUS_SUCCESS) continue;
        Contact f = {.id = (uint32_t)id + 1, .sure = !s->knows_palms, .x = share(x, s->x0, s->x1), .y = 1 - share(y, s->y0, s->y1)};
        USAGE on[16];
        ULONG held = COUNT(on);
        if (HidP_GetUsages(HidP_Input, PAGE_DIGITIZER, s->link, on, &held, p->how, (PCHAR)data, size) == HIDP_STATUS_SUCCESS) {
            for (ULONG j = 0; j < held; j++) { if (on[j] == USE_TIP) f.down = true; if (on[j] == USE_SURE) f.sure = true; }
        }
        c[n++] = f;
    }
    USAGE pressed[8];
    ULONG held = COUNT(pressed);
    if (HidP_GetUsages(HidP_Input, PAGE_BUTTON, 0, pressed, &held, p->how, (PCHAR)data, size) == HIDP_STATUS_SUCCESS && held) g_last_press = now_s();
    on_report(p->dev, c, n, count);
}

static void on_raw(HRAWINPUT in) {
    RAWINPUTHEADER h;
    UINT size = sizeof h;
    if (GetRawInputData(in, RID_HEADER, &h, &size, sizeof h) == (UINT)-1) return;
    if (h.dwType == RIM_TYPEKEYBOARD) {
        // Only when a key was pressed, never which: the rest is not even fetched. This app's own have no device.
        if (h.hDevice) g_last_key = now_s();
        return;
    }
    if (h.dwType != RIM_TYPEHID) return;
    static union { RAWINPUT in; BYTE room[4096]; } r;
    size = sizeof r;
    if (GetRawInputData(in, RID_INPUT, &r, &size, sizeof h) == (UINT)-1) return;
    Pad *p = pad_for(h.hDevice);
    DWORD each = r.in.data.hid.dwSizeHid;
    if (!p->ok || !each || (uint64_t)each * r.in.data.hid.dwCount > sizeof r - offsetof(RAWINPUT, data.hid.bRawData)) return;
    for (DWORD i = 0; i < r.in.data.hid.dwCount; i++) read_report(p, r.in.data.hid.bRawData + i * each, each);
}

uint32_t eg_devices(void) {
    RAWINPUTDEVICELIST all[128];
    UINT n = COUNT(all), pads = 0;
    n = GetRawInputDeviceList(all, &n, sizeof *all);
    if (n == (UINT)-1) return 0;
    for (UINT i = 0; i < n; i++) {
        if (all[i].dwType != RIM_TYPEHID) continue;
        RID_DEVICE_INFO d = {.cbSize = sizeof d};
        UINT size = sizeof d;
        if (GetRawInputDeviceInfoW(all[i].hDevice, RIDI_DEVICEINFO, &d, &size) == (UINT)-1) continue;
        pads += d.hid.usUsagePage == PAGE_DIGITIZER && d.hid.usUsage == USE_TOUCHPAD;
    }
    return pads;
}

static bool g_listening;

static bool listening_wanted(void) {
    if (g_locked) return false;
    if (showing() || g_corners) return true;
    for (int i = 0; i < 4; i++) if (g_band[i] > 0) return true;
    return false;
}

// Lets go of the touchpad whenever no touch could matter: paused, locked, or every edge off.
static void sync_devices(void) {
    bool want = listening_wanted();
    if (want == g_listening || !g_wnd) return;
    DWORD how = want ? RIDEV_INPUTSINK | RIDEV_DEVNOTIFY : RIDEV_REMOVE;
    RAWINPUTDEVICE d[2] = {
        {PAGE_DIGITIZER, USE_TOUCHPAD, how, want ? g_wnd : NULL},
        {PAGE_DESKTOP, 0x06, want ? RIDEV_INPUTSINK : RIDEV_REMOVE, want ? g_wnd : NULL},
    };
    // One at a time, so that the touchpad works even where the keyboard is refused.
    g_listening = RegisterRawInputDevices(&d[0], 1, sizeof *d) ? want : false;
    RegisterRawInputDevices(&d[1], 1, sizeof *d);
    if (!want) { release_pointer(); cancel_touch(); forget_pads(); }
}

void eg_bands(float l, float r, float t, float b, uint32_t live) {
    g_band[0] = l; g_band[1] = r; g_band[2] = t; g_band[3] = b;
    g_live = live != 0;
    sync_devices();
}

void eg_corners(uint32_t mask, float w, float h) { g_corners = mask; g_corner_w = w; g_corner_h = h; }

// ---- text -------------------------------------------------------------------------------------------

// A copy of `n` bytes of UTF-8 as Windows wants it, to be freed; NULL if it is not text or holds a NUL.
static wchar_t *wide(const uint8_t *p, size_t n) {
    if (n > 32767 || memchr(p, 0, n)) return NULL;
    wchar_t *w = calloc(n + 1, sizeof *w);
    if (w && n && !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (const char *)p, (int)n, w, (int)n)) { free(w); return NULL; }
    return w;
}

static uint32_t give(const wchar_t *s, uint8_t *out, size_t cap) {
    int n = WideCharToMultiByte(CP_UTF8, 0, s, -1, NULL, 0, NULL, NULL) - 1;
    if (n <= 0 || (size_t)n > cap) return 0;
    WideCharToMultiByte(CP_UTF8, 0, s, (int)wcslen(s), (char *)out, (int)cap, NULL, NULL);
    return (uint32_t)n;
}

// A tab would be taken for the end of a field.
static void no_tabs(wchar_t *s) { for (; *s; s++) if (*s < L' ') *s = L' '; }

// ---- apps -------------------------------------------------------------------------------------------

#define LONGEST 1024
typedef struct { wchar_t path[LONGEST], name[256]; } App;

static const wchar_t *file_of(const wchar_t *path) {
    const wchar_t *s = wcsrchr(path, L'\\');
    return s ? s + 1 : path;
}

// What the program calls itself, or else its file's name.
static void name_app(App *a) {
    wcsncpy_s(a->name, COUNT(a->name), file_of(a->path), _TRUNCATE);
    wchar_t *dot = wcsrchr(a->name, L'.');
    if (dot) *dot = 0;
    DWORD none, size = GetFileVersionInfoSizeW(a->path, &none);
    void *about = size ? malloc(size) : NULL;
    struct { WORD language, page; } *t;
    UINT n = 0;
    if (about && GetFileVersionInfoW(a->path, 0, size, about) &&
        VerQueryValueW(about, L"\\VarFileInfo\\Translation", (void **)&t, &n) && n >= sizeof *t) {
        wchar_t key[64], *said = NULL;
        swprintf_s(key, COUNT(key), L"\\StringFileInfo\\%04x%04x\\FileDescription", t->language, t->page);
        if (VerQueryValueW(about, key, (void **)&said, &n) && n > 1 && said[0]) wcsncpy_s(a->name, COUNT(a->name), said, _TRUNCATE);
    }
    free(about);
    no_tabs(a->name);
}

static DWORD owner_of(HWND w) {
    DWORD pid = 0;
    wchar_t cls[64] = L"";
    GetClassNameW(w, cls, COUNT(cls));
    if (!wcscmp(cls, L"ApplicationFrameWindow")) {
        // An app from the Store: its frame belongs to Windows, and only what is inside to the app.
        HWND in = FindWindowExW(w, NULL, L"Windows.UI.Core.CoreWindow", NULL);
        if (!in) return 0;
        w = in;
    }
    GetWindowThreadProcessId(w, &pid);
    return pid;
}

static bool path_of(DWORD pid, wchar_t *out, DWORD cap) {
    HANDLE p = pid ? OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid) : NULL;
    bool ok = p && QueryFullProcessImageNameW(p, 0, out, &cap);
    if (p) CloseHandle(p);
    return ok;
}

// The file's name in small letters, such as "chrome.exe": what settings know a program by.
static uint32_t give_id(const wchar_t *path, uint8_t *out, size_t cap) {
    wchar_t id[256];
    wcsncpy_s(id, COUNT(id), file_of(path), _TRUNCATE);
    CharLowerW(id);
    return give(id, out, cap);
}

typedef struct { HWND w; DWORD pid; } Open;
static Open g_open[64];
static uint32_t g_open_count;

// Windows lists its windows from front to back, so the most recently used come first.
static BOOL CALLBACK add_open(HWND w, LPARAM u) {
    (void)u;
    BOOL cloaked = FALSE;
    if (!IsWindowVisible(w) || GetWindow(w, GW_OWNER) || !GetWindowTextLengthW(w)) return TRUE;
    if (GetWindowLongPtrW(w, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) return TRUE;
    if (SUCCEEDED(DwmGetWindowAttribute(w, DWMWA_CLOAKED, &cloaked, sizeof cloaked)) && cloaked) return TRUE;
    DWORD pid = owner_of(w);
    if (!pid) return TRUE;
    for (uint32_t i = 0; i < g_open_count; i++) if (g_open[i].pid == pid) return TRUE;
    g_open[g_open_count++] = (Open){w, pid};
    return g_open_count < COUNT(g_open);
}

uint32_t eg_open_apps(void) {
    g_open_count = 0;
    EnumWindows(add_open, 0);
    return g_open_count;
}

// "path \t name \t process id"
uint32_t eg_open_app(uint32_t i, uint8_t *out, size_t cap) {
    if (i >= g_open_count) return 0;
    App a;
    if (!path_of(g_open[i].pid, a.path, COUNT(a.path))) return 0;
    name_app(&a);
    wchar_t line[COUNT(a.path) + COUNT(a.name) + 16];
    swprintf_s(line, COUNT(line), L"%s\t%s\t%lu", a.path, a.name, g_open[i].pid);
    return give(line, out, cap);
}

static void bring_up(HWND w) {
    if (IsIconic(w)) ShowWindow(w, SW_RESTORE);
    // Windows lets the program that had the last input choose who is in front. This input does nothing else.
    INPUT none = {.type = INPUT_MOUSE};
    SendInput(1, &none, sizeof none);
    SetForegroundWindow(w);
}

void eg_switch_to(int32_t pid) {
    for (uint32_t i = 0; i < g_open_count; i++) if (g_open[i].pid == (DWORD)pid && IsWindow(g_open[i].w)) { bring_up(g_open[i].w); return; }
}

uint32_t eg_front_app(uint8_t *out, size_t cap) {
    wchar_t path[LONGEST];
    HWND w = GetForegroundWindow();
    return w && path_of(owner_of(w), path, COUNT(path)) ? give_id(path, out, cap) : 0;
}

// A file on a drive of this computer: no web address, and nothing on a network.
static bool is_local(const wchar_t *p) {
    wchar_t drive[] = {p[0], L':', L'\\', 0};
    if (!((p[0] | 32) >= L'a' && (p[0] | 32) <= L'z') || p[1] != L':' || p[2] != L'\\') return false;
    if (GetDriveTypeW(drive) == DRIVE_REMOTE) return false;
    DWORD is = GetFileAttributesW(p);
    return is != INVALID_FILE_ATTRIBUTES;
}

// Opens a local app or file. Returns 0 if refused or missing.
uint32_t eg_open(const uint8_t *p, size_t n) {
    wchar_t *path = wide(p, n);
    bool ok = path && is_local(path) && (INT_PTR)ShellExecuteW(NULL, NULL, path, NULL, NULL, SW_SHOWNORMAL) > 32;
    free(path);
    return ok;
}

uint32_t eg_run_shortcut(const uint8_t *p, size_t n) { (void)p; (void)n; return 0; }  // only macOS has them

// ---- choosing an app -----------------------------------------------------------------------------------

static wchar_t *g_picked;  // "path \t name \t id"

uint32_t eg_picked(uint8_t *out, size_t cap) { return g_picked ? give(g_picked, out, cap) : 0; }

static DWORD WINAPI choose(void *tag) {
    if (FAILED(CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE))) return 0;
    IFileOpenDialog *d = NULL;
    IShellItem *from = NULL, *got = NULL;
    PWSTR path = NULL;
    if (SUCCEEDED(CoCreateInstance(&CLSID_FileOpenDialog, NULL, CLSCTX_INPROC_SERVER, &IID_IFileOpenDialog, (void **)&d))) {
        const COMDLG_FILTERSPEC apps = {L"Apps", L"*.exe;*.lnk"};
        IFileOpenDialog_SetFileTypes(d, 1, &apps);
        IFileOpenDialog_SetTitle(d, L"Choose an app");
        IFileOpenDialog_SetOkButtonLabel(d, L"Add");
        IFileOpenDialog_SetOptions(d, FOS_FILEMUSTEXIST | FOS_FORCEFILESYSTEM | FOS_DONTADDTORECENT);
        // The Start menu's own list. A shortcut chosen there gives the app it stands for.
        if (SUCCEEDED(SHGetKnownFolderItem(&FOLDERID_CommonPrograms, KF_FLAG_DEFAULT, NULL, &IID_IShellItem, (void **)&from))) {
            IFileOpenDialog_SetDefaultFolder(d, from);
            IShellItem_Release(from);
        }
        if (SUCCEEDED(IFileOpenDialog_Show(d, NULL)) && SUCCEEDED(IFileOpenDialog_GetResult(d, &got))) {
            IShellItem_GetDisplayName(got, SIGDN_FILESYSPATH, &path);
            IShellItem_Release(got);
        }
        IFileOpenDialog_Release(d);
    }
    size_t room = LONGEST + 256 + 256;
    wchar_t *line = path && wcslen(path) < LONGEST ? calloc(room, sizeof *line) : NULL;
    if (line) {
        App a = {0};
        wchar_t id[256];
        wcscpy_s(a.path, COUNT(a.path), path);
        name_app(&a);
        wcsncpy_s(id, COUNT(id), file_of(path), _TRUNCATE);
        CharLowerW(id);
        swprintf_s(line, room, L"%s\t%s\t%s", a.path, a.name, id);
        if (!PostMessageW(g_wnd, MSG_PICKED, (WPARAM)tag, (LPARAM)line)) free(line);
    }
    CoTaskMemFree(path);
    CoUninitialize();
    return 0;
}

static void in_background(LPTHREAD_START_ROUTINE run, void *arg) {
    HANDLE t = CreateThread(NULL, 0, run, arg, 0, NULL);
    if (t) CloseHandle(t);
}

void eg_pick_app(uint32_t tag) { in_background(choose, (void *)(uintptr_t)tag); }

// ---- icons ----------------------------------------------------------------------------------------------

// The icon of the app at a path: `side` by `side` points of red, green, blue and alpha.
uint32_t eg_icon(const uint8_t *p, size_t n, uint32_t side, uint8_t *out, size_t cap) {
    if (!side || side > 256 || cap < (size_t)side * side * 4) return 0;
    wchar_t *path = wide(p, n);
    IShellItemImageFactory *f = NULL;
    HBITMAP b = NULL;
    bool ok = false;
    HRESULT com = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    if (path && is_local(path) && SUCCEEDED(SHCreateItemFromParsingName(path, NULL, &IID_IShellItemImageFactory, (void **)&f))) {
        SIZE want = {(LONG)side, (LONG)side};
        if (SUCCEEDED(IShellItemImageFactory_GetImage(f, want, SIIGBF_ICONONLY, &b))) {
            BITMAPINFO how = {.bmiHeader = {.biSize = sizeof(BITMAPINFOHEADER), .biWidth = (LONG)side, .biHeight = -(LONG)side, .biPlanes = 1, .biBitCount = 32}};
            BITMAP is;
            HDC dc = GetDC(NULL);
            ok = GetObjectW(b, sizeof is, &is) && is.bmWidth == (LONG)side && labs(is.bmHeight) == (LONG)side &&
                 GetDIBits(dc, b, 0, side, out, &how, DIB_RGB_COLORS) == (int)side;
            ReleaseDC(NULL, dc);
            DeleteObject(b);
        }
        IShellItemImageFactory_Release(f);
    }
    if (SUCCEEDED(com)) CoUninitialize();
    free(path);
    // Windows gives blue first, and each colour already dimmed by its alpha.
    bool seen = false;
    for (size_t i = 0; ok && i < (size_t)side * side; i++) seen |= out[i * 4 + 3] != 0;
    for (size_t i = 0; ok && i < (size_t)side * side; i++) {
        uint8_t *c = out + i * 4, blue = c[0];
        uint32_t a = seen ? c[3] : 255;
        c[0] = c[2]; c[2] = blue; c[3] = (uint8_t)a;
        if (a) for (int k = 0; k < 3; k++) { uint32_t v = (c[k] * 255u + a / 2) / a; c[k] = (uint8_t)(v > 255 ? 255 : v); }
    }
    return ok;
}

// ---- brightness -------------------------------------------------------------------------------------------
//
// Only a built-in screen has it, and only through WMI, which can take a tenth of a second to answer. So a
// slide adds up here while the thread is busy, and the thread always goes for the newest total.

static volatile LONG g_dim_by;  // steps not yet taken, 64 to the whole range
static HANDLE g_dim_event;

static BSTR text(const wchar_t *s) { return SysAllocString(s); }

// The first object a question to WMI finds.
static IWbemClassObject *ask_wmi(IWbemServices *wmi, const wchar_t *question) {
    IEnumWbemClassObject *all = NULL;
    IWbemClassObject *one = NULL;
    BSTR lang = text(L"WQL"), q = text(question);
    if (SUCCEEDED(IWbemServices_ExecQuery(wmi, lang, q, WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY, NULL, &all))) {
        ULONG n = 0;
        IEnumWbemClassObject_Next(all, 3000, 1, &one, &n);
        IEnumWbemClassObject_Release(all);
    }
    SysFreeString(lang);
    SysFreeString(q);
    return one;
}

static int brightness(IWbemServices *wmi) {
    IWbemClassObject *o = ask_wmi(wmi, L"SELECT CurrentBrightness FROM WmiMonitorBrightness WHERE Active=TRUE");
    if (!o) return -1;
    VARIANT v;
    VariantInit(&v);
    int now = SUCCEEDED(IWbemClassObject_Get(o, L"CurrentBrightness", 0, &v, NULL, NULL)) && V_VT(&v) == VT_UI1 ? V_UI1(&v) : -1;
    VariantClear(&v);
    IWbemClassObject_Release(o);
    return now;
}

static void set_brightness(IWbemServices *wmi, int to) {
    IWbemClassObject *o = ask_wmi(wmi, L"SELECT * FROM WmiMonitorBrightnessMethods WHERE Active=TRUE"), *cls = NULL, *sig = NULL, *in = NULL;
    if (!o) return;
    VARIANT where, v;
    VariantInit(&where);
    BSTR name = text(L"WmiMonitorBrightnessMethods"), call = text(L"WmiSetBrightness");
    if (SUCCEEDED(IWbemClassObject_Get(o, L"__PATH", 0, &where, NULL, NULL)) && V_VT(&where) == VT_BSTR &&
        SUCCEEDED(IWbemServices_GetObject(wmi, name, 0, NULL, &cls, NULL)) &&
        SUCCEEDED(IWbemClassObject_GetMethod(cls, call, 0, &sig, NULL)) && sig && SUCCEEDED(IWbemClassObject_SpawnInstance(sig, 0, &in))) {
        V_VT(&v) = VT_I4; V_I4(&v) = 0;
        IWbemClassObject_Put(in, L"Timeout", 0, &v, 0);
        V_VT(&v) = VT_UI1; V_UI1(&v) = (BYTE)to;
        IWbemClassObject_Put(in, L"Brightness", 0, &v, 0);
        IWbemServices_ExecMethod(wmi, V_BSTR(&where), call, 0, NULL, in, NULL, NULL);
    }
    if (in) IWbemClassObject_Release(in);
    if (sig) IWbemClassObject_Release(sig);
    if (cls) IWbemClassObject_Release(cls);
    IWbemClassObject_Release(o);
    VariantClear(&where);
    SysFreeString(name);
    SysFreeString(call);
}

static IWbemServices *reach_wmi(void) {
    IWbemLocator *l = NULL;
    IWbemServices *wmi = NULL;
    if (FAILED(CoCreateInstance(&CLSID_WbemLocator, NULL, CLSCTX_INPROC_SERVER, &IID_IWbemLocator, (void **)&l))) return NULL;
    BSTR at = text(L"ROOT\\WMI");
    if (FAILED(IWbemLocator_ConnectServer(l, at, NULL, NULL, NULL, 0, NULL, NULL, &wmi))) wmi = NULL;
    SysFreeString(at);
    IWbemLocator_Release(l);
    if (wmi) CoSetProxyBlanket((IUnknown *)wmi, RPC_C_AUTHN_WINNT, RPC_C_AUTHZ_NONE, NULL, RPC_C_AUTHN_LEVEL_CALL, RPC_C_IMP_LEVEL_IMPERSONATE, NULL, EOAC_NONE);
    return wmi;
}

static DWORD WINAPI dimmer(void *u) {
    (void)u;
    if (FAILED(CoInitializeEx(NULL, COINIT_MULTITHREADED))) return 0;
    IWbemServices *wmi = NULL;
    double at = 0, when = -100;
    for (;;) {
        WaitForSingleObject(g_dim_event, INFINITE);
        LONG by = InterlockedExchange(&g_dim_by, 0);
        if (!by || (!wmi && !(wmi = reach_wmi()))) continue;
        // Something else may have changed it since the last slide.
        if (now_s() - when > 1) at = brightness(wmi);
        if (at < 0) continue;
        int was = (int)lround(at);
        at = fmin(100, fmax(0, at + by * 100.0 / 64));
        if ((int)lround(at) != was) set_brightness(wmi, (int)lround(at));
        when = now_s();
    }
}

static void dim(int by) {
    if (!g_dim_event) {
        g_dim_event = CreateEventW(NULL, FALSE, FALSE, NULL);
        if (!g_dim_event) return;
        in_background(dimmer, NULL);
    }
    InterlockedExchangeAdd(&g_dim_by, by);
    SetEvent(g_dim_event);
}

// ---- keys ------------------------------------------------------------------------------------------------

static void key(WORD vk, bool up) {
    bool far_key = (vk >= VK_PRIOR && vk <= VK_DOWN) || vk == VK_LWIN || (vk >= VK_VOLUME_MUTE && vk <= VK_MEDIA_PLAY_PAUSE);
    INPUT i = {.type = INPUT_KEYBOARD, .ki = {.wVk = vk, .wScan = (WORD)MapVirtualKeyW(vk, MAPVK_VK_TO_VSC),
        .dwFlags = (up ? KEYEVENTF_KEYUP : 0) | (far_key ? KEYEVENTF_EXTENDEDKEY : 0)}};
    SendInput(1, &i, sizeof i);
}

// How many presses of the volume key `by` steps come to, a fifty-first being left for the next time:
// Windows has 50 steps where a slide has 64.
static int volume_presses(int by) {
    static int rest;
    rest += by * 50;
    int n = rest / 64;
    rest -= n * 64;
    return n;
}

// The numbers are macOS's: 0 and 1 volume up and down, 2 and 3 brightness up and down, 7 mute, 16 play.
void eg_media_key(uint32_t k, uint32_t fine) {
    (void)fine;
    if (k == 2 || k == 3) { dim(k == 2 ? 1 : -1); return; }
    int n = k == 0 || k == 1 ? volume_presses(k == 0 ? 1 : -1) : 1;
    WORD vk = k == 7 ? VK_VOLUME_MUTE : k == 16 ? VK_MEDIA_PLAY_PAUSE : n > 0 ? VK_VOLUME_UP : VK_VOLUME_DOWN;
    for (n = abs(n); n > 0; n--) { key(vk, false); key(vk, true); }
}

// `code` is a Windows key code; 0 with the Windows key held locks the screen, which no key press may do.
void eg_key(uint32_t code, uint32_t mods) {
    if (!code) { LockWorkStation(); return; }
    const WORD with[] = {VK_SHIFT, VK_CONTROL, VK_MENU, VK_LWIN};
    for (int i = 0; i < 4; i++) if (mods >> i & 1) key(with[i], false);
    key((WORD)code, false);
    key((WORD)code, true);
    for (int i = 3; i >= 0; i--) if (mods >> i & 1) key(with[i], true);
}

void eg_haptic(void) {}  // touchpads on Windows offer it to no one yet

// ---- notification area -------------------------------------------------------------------------------------

static bool g_icon_on, g_active = true;
static UINT g_taskbar_made;  // Explorer started again, and forgot every icon

static void tray(DWORD what) {
    NOTIFYICONDATAW d = {.cbSize = sizeof d, .hWnd = g_wnd, .uID = 1, .uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP, .uCallbackMessage = MSG_TRAY};
    d.hIcon = LoadImageW(GetModuleHandleW(NULL), MAKEINTRESOURCEW(1), IMAGE_ICON, GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), LR_SHARED);
    if (!d.hIcon) d.hIcon = LoadIconW(NULL, IDI_APPLICATION);
    wcscpy_s(d.szTip, COUNT(d.szTip), g_active ? L"Eave" : L"Eave (paused)");
    Shell_NotifyIconW(what, &d);
    if (what == NIM_ADD) { d.uVersion = NOTIFYICON_VERSION_4; Shell_NotifyIconW(NIM_SETVERSION, &d); }
}

void eg_menu_bar(uint32_t shown, uint32_t active) {
    bool was = g_icon_on, same = g_active == (active != 0);
    g_active = active != 0;
    g_icon_on = shown != 0;
    if (g_icon_on && !was) tray(NIM_ADD);
    else if (!g_icon_on && was) tray(NIM_DELETE);
    else if (g_icon_on && !same) tray(NIM_MODIFY);
}

// Menu numbers: 1 settings, 2 gestures on or off, 3 quit, 4 guided tour.
static void show_menu(void) {
    HMENU m = CreatePopupMenu();
    POINT p;
    GetCursorPos(&p);
    AppendMenuW(m, MF_STRING, 1, L"Settings…");
    AppendMenuW(m, MF_STRING, 4, L"Guided Tour");
    AppendMenuW(m, MF_STRING | (g_active ? MF_CHECKED : 0), 2, L"Gestures");
    AppendMenuW(m, MF_SEPARATOR, 0, NULL);
    AppendMenuW(m, MF_STRING, 3, L"Quit Eave");
    SetMenuDefaultItem(m, 1, FALSE);
    SetForegroundWindow(g_wnd);  // or it would stay open when you click elsewhere
    int got = TrackPopupMenu(m, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | (GetSystemMetrics(SM_MENUDROPALIGNMENT) ? TPM_RIGHTALIGN : 0), p.x, p.y, 0, g_wnd, NULL);
    DestroyMenu(m);
    if (got) push((EgEvent){.kind = EV_MENU, .touch = (uint32_t)got});
}

// ---- the hidden window -------------------------------------------------------------------------------------

static void set_locked(bool on) {
    g_locked = on;
    sync_devices();
}

static LRESULT CALLBACK on_message(HWND w, UINT m, WPARAM a, LPARAM b) {
    if (m == g_taskbar_made && m) { if (g_icon_on) tray(NIM_ADD); return 0; }
    switch (m) {
    case WM_INPUT: on_raw((HRAWINPUT)b); break;  // Windows asks for these to go on to DefWindowProc
    case WM_INPUT_DEVICE_CHANGE: SetTimer(w, TIMER_DEVICES, 500, NULL); return 0;
    case WM_TIMER:
        if (a == TIMER_WATCHDOG) watchdog();
        if (a == TIMER_DEVICES) { KillTimer(w, TIMER_DEVICES); forget_pads(); push((EgEvent){.kind = EV_LOOK}); }
        return 0;
    case WM_WTSSESSION_CHANGE:
        if (a == WTS_SESSION_LOCK || a == WTS_CONSOLE_DISCONNECT || a == WTS_REMOTE_DISCONNECT) set_locked(true);
        if (a == WTS_SESSION_UNLOCK || a == WTS_CONSOLE_CONNECT || a == WTS_REMOTE_CONNECT) set_locked(false);
        return 0;
    case WM_SETTINGCHANGE: case WM_DWMCOLORIZATIONCOLORCHANGED: push((EgEvent){.kind = EV_LOOK}); break;
    case MSG_TRAY:
        if (LOWORD(b) == WM_CONTEXTMENU) show_menu();
        if (LOWORD(b) == NIN_SELECT || LOWORD(b) == NIN_KEYSELECT) push((EgEvent){.kind = EV_MENU, .touch = 1});
        return 0;
    case MSG_PICKED:
        free(g_picked);
        g_picked = (wchar_t *)b;
        push((EgEvent){.kind = EV_PICKED, .touch = (uint32_t)a});
        return 0;
    case MSG_SHOW: push((EgEvent){.kind = EV_MENU, .touch = 1}); return 0;
    case WM_CLOSE: return 0;
    case WM_ENDSESSION: if (a) release_pointer(); return 0;
#ifdef EAVE_TEST_TOUCH
    // Only in the build that windows/test.sh makes: a finger's place from another program. `a` is how many
    // fingers, `b` where the first is, in ten-thousandths.
    case MSG_TEST_TOUCH: {
        Contact c[2] = {{1, a > 0, true, LOWORD(b) / 10000.0f, HIWORD(b) / 10000.0f}, {2, a > 1, true, 0.5f, 0.5f}};
        on_report((HANDLE)1, c, 2, 2);
        return 0;
    }
#endif
    }
    return DefWindowProcW(w, m, a, b);
}

static void CALLBACK on_front(HWINEVENTHOOK h, DWORD e, HWND w, LONG o, LONG c, DWORD thread, DWORD t) {
    (void)h; (void)e; (void)o; (void)c; (void)thread; (void)t;
    DWORD pid = 0;
    if (w) GetWindowThreadProcessId(w, &pid);
    bool mine = pid == GetCurrentProcessId();
    if (mine == g_focus) return;
    g_focus = mine;
    sync_devices();
    push((EgEvent){.kind = EV_FOCUS, .touch = mine});
}

static void goodbye(void) {
    release_pointer();
    if (g_icon_on) tray(NIM_DELETE);
}

// Returns 0, or -1 if Eave is running already, which then shows its window.
int32_t eg_start(void) {
    if (g_wnd) return 0;
    SetDllDirectoryW(L"");  // never load a library from the current folder
    CreateMutexW(NULL, FALSE, L"Local\\" WND_CLASS);
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        HWND first = FindWindowW(WND_CLASS, NULL);
        DWORD pid = 0;
        if (first) GetWindowThreadProcessId(first, &pid);
        if (pid) AllowSetForegroundWindow(pid);
        if (first) PostMessageW(first, MSG_SHOW, 0, 0);
        return -1;
    }
    WNDCLASSEXW c = {.cbSize = sizeof c, .lpfnWndProc = on_message, .hInstance = GetModuleHandleW(NULL), .lpszClassName = WND_CLASS};
    RegisterClassExW(&c);
    // Not a message-only window: those are not told about themes, or about Explorer starting again.
    g_wnd = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, WND_CLASS, L"Eave touch", WS_POPUP, 0, 0, 0, 0, NULL, NULL, c.hInstance, NULL);
    if (!g_wnd) return -1;
    g_taskbar_made = RegisterWindowMessageW(L"TaskbarCreated");
    WTSRegisterSessionNotification(g_wnd, NOTIFY_FOR_THIS_SESSION);
    SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, NULL, on_front, 0, 0, WINEVENT_OUTOFCONTEXT);
    atexit(goodbye);
    return 0;
}

// ---- windows ------------------------------------------------------------------------------------------------

static BOOL CALLBACK is_settings(HWND w, LPARAM out) {
    wchar_t t[16] = L"";
    GetWindowTextW(w, t, COUNT(t));
    if (wcscmp(t, L"Eave") || !(GetWindowLongPtrW(w, GWL_STYLE) & WS_CAPTION)) return TRUE;
    *(HWND *)out = w;
    return FALSE;
}

static HWND settings_window(void) {
    HWND w = NULL;
    EnumThreadWindows(GetCurrentThreadId(), is_settings, (LPARAM)&w);
    return w;
}

// Gives the settings window the height its page needs, keeping its top where it is and all of it on screen.
void eg_fit(float height) {
    HWND w = settings_window();
    if (!w || IsZoomed(w) || IsIconic(w)) return;
    RECT f, in;
    MONITORINFO on = {.cbSize = sizeof on};
    if (!GetWindowRect(w, &f) || !GetClientRect(w, &in) || !GetMonitorInfoW(MonitorFromWindow(w, MONITOR_DEFAULTTONEAREST), &on)) return;
    LONG frame = (f.bottom - f.top) - in.bottom, room = on.rcWork.bottom - on.rcWork.top;
    LONG h = lround(height * GetDpiForWindow(w) / 96.0) + frame, y = f.top;
    if (h > room) h = room;
    if (y + h > on.rcWork.bottom) y = on.rcWork.bottom - h;
    SetWindowPos(w, NULL, f.left, y, f.right - f.left, h, SWP_NOZORDER | SWP_NOACTIVATE);
}

void eg_clear(void) {}
void eg_card(void) {}

void eg_front(void) {
    HWND w = settings_window();
    if (w) bring_up(w);
}

// Usable area of the screen under the pointer, as the interface counts: points from the screen's top left.
void eg_screen(float *x, float *y, float *w, float *h) {
    POINT p = {0, 0};
    GetCursorPos(&p);
    HMONITOR m = MonitorFromPoint(p, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO on = {.cbSize = sizeof on};
    UINT dx = 96, dy = 96;
    GetMonitorInfoW(m, &on);
    // Loaded by hand because its library is missing from some editions of Windows.
    HMODULE s = LoadLibraryExW(L"shcore.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    HRESULT (WINAPI *dpi)(HMONITOR, int, UINT *, UINT *) = s ? (void *)GetProcAddress(s, "GetDpiForMonitor") : NULL;
    if (!dpi || FAILED(dpi(m, 0, &dx, &dy)) || !dx) dx = 96;
    if (s) FreeLibrary(s);
    float k = (float)dx / 96;
    *x = (float)on.rcMonitor.left + (float)(on.rcWork.left - on.rcMonitor.left) / k;
    *y = (float)on.rcMonitor.top + (float)(on.rcWork.top - on.rcMonitor.top) / k;
    *w = (float)(on.rcWork.right - on.rcWork.left) / k;
    *h = (float)(on.rcWork.bottom - on.rcWork.top) / k;
}

// ---- settings of Windows itself --------------------------------------------------------------------------------

uint32_t eg_allowed(void) { return 1; }  // Windows asks for no permission
void eg_ask(void) {}

static DWORD number_at(const wchar_t *where, const wchar_t *name, DWORD otherwise) {
    DWORD v, size = sizeof v;
    return RegGetValueW(HKEY_CURRENT_USER, where, name, RRF_RT_REG_DWORD, NULL, &v, &size) == ERROR_SUCCESS ? v : otherwise;
}

uint32_t eg_is_dark(void) { return !number_at(L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", L"AppsUseLightTheme", 1); }

uint32_t eg_accent(void) {
    DWORD c = number_at(L"Software\\Microsoft\\Windows\\DWM", L"AccentColor", 0xffd47800);  // blue, green, red
    return (c & 0xff) << 16 | (c & 0xff00) | (c >> 16 & 0xff);
}

uint32_t eg_calm(void) {
    BOOL moves = TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &moves, 0);
    return !moves;
}

#define AT_LOGIN L"Software\\Microsoft\\Windows\\CurrentVersion\\Run"

static bool my_line(wchar_t *out, DWORD cap) {
    wchar_t path[LONGEST];
    DWORD n = GetModuleFileNameW(NULL, path, COUNT(path));
    return n && n < COUNT(path) && swprintf_s(out, cap, L"\"%s\"", path) > 0;
}

// Only if it would open this copy of the app.
uint32_t eg_login(void) {
    wchar_t mine[LONGEST + 2], set[LONGEST + 2];
    DWORD size = sizeof set;
    return my_line(mine, COUNT(mine)) && RegGetValueW(HKEY_CURRENT_USER, AT_LOGIN, L"Eave", RRF_RT_REG_SZ, NULL, set, &size) == ERROR_SUCCESS && !_wcsicmp(mine, set);
}

uint32_t eg_set_login(uint32_t on) {
    if (!on) {
        LSTATUS gone = RegDeleteKeyValueW(HKEY_CURRENT_USER, AT_LOGIN, L"Eave");
        return gone == ERROR_SUCCESS || gone == ERROR_FILE_NOT_FOUND;
    }
    wchar_t mine[LONGEST + 2];
    return my_line(mine, COUNT(mine)) &&
           RegSetKeyValueW(HKEY_CURRENT_USER, AT_LOGIN, L"Eave", REG_SZ, mine, (DWORD)((wcslen(mine) + 1) * sizeof *mine)) == ERROR_SUCCESS;
}

void eg_copy(const uint8_t *p, size_t n) {
    wchar_t *s = wide(p, n);
    size_t size = s ? (wcslen(s) + 1) * sizeof *s : 0;
    HGLOBAL g = size ? GlobalAlloc(GMEM_MOVEABLE, size) : NULL;
    if (g && OpenClipboard(g_wnd)) {
        memcpy(GlobalLock(g), s, size);
        GlobalUnlock(g);
        EmptyClipboard();
        if (SetClipboardData(CF_UNICODETEXT, g)) g = NULL;  // Windows has it now
        CloseClipboard();
    }
    if (g) GlobalFree(g);
    free(s);
}

uint32_t eg_bundle(uint8_t *out, size_t cap) {
    wchar_t path[LONGEST];
    DWORD n = GetModuleFileNameW(NULL, path, COUNT(path));
    return n && n < COUNT(path) ? give(path, out, cap) : 0;
}

// ---- a newer version --------------------------------------------------------------------------------------------
//
// Not on Windows yet. Eave only replaces itself with an app this project signed, and there is no certificate
// for Windows to check. Until there is, it does not look, and the interface does not offer to.

void eg_updates(uint32_t on) { (void)on; }
void eg_check(void) {}
uint32_t eg_newest(uint8_t *out, size_t cap) { (void)out; (void)cap; return 0; }
void eg_update(void) {}
void eg_reopen(void) {}
