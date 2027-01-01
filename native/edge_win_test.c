// Feeds made-up touches to the Windows half. windows/test.sh runs it; it never moves or presses anything.
#include "edge_win.c"

static int bad;
#define CHECK(x) do { if (!(x)) { bad++; printf("FAILED line %d: %s\n", __LINE__, #x); } } while (0)

static HANDLE dev = (HANDLE)1;
static void none(void) { on_frame(dev, NULL, 0); }
static void one(uint32_t id, float x, float y) { on_frame(dev, &(Contact){id, true, true, x, y}, 1); }
static void two(uint32_t a, uint32_t b) { on_frame(dev, (Contact[]){{a, true, true, 0.97f, 0.5f}, {b, true, true, 0.5f, 0.5f}}, 2); }
// Empties the queue; writes each event's finger count, such as "1120".
static const char *got(void) {
    static char s[RING + 1]; size_t n = 0; EgEvent e;
    while (eg_next(&e)) s[n++] = e.kind == EV_FRAME ? (char)('0' + e.fingers) : 'x';
    s[n] = 0; return s;
}

static void touches(void) {
    eg_bands(0.09f, 0.09f, 0, 0, 0);
    one(1, 0.5f, 0.5f); one(1, 0.97f, 0.5f); none();
    CHECK(!strcmp(got(), "") && !eg_waiting());  // began in the middle
    one(1, 0.97f, 0.5f); CHECK(eg_waiting()); one(1, 0.97f, 0.6f); none();
    CHECK(!strcmp(got(), "110"));
    one(1, 0.97f, 0.5f); two(1, 2); two(1, 2); one(1, 0.97f, 0.5f); none();
    CHECK(!strcmp(got(), "120"));  // the lift always arrives
    one(1, 0.97f, 0.5f); one(2, 0.97f, 0.9f); one(2, 0.97f, 0.95f); none();
    CHECK(!strcmp(got(), "120"));  // another finger took its place: no jump
    one(1, 0.97f, 0.5f); cancel_touch(); cancel_touch();
    CHECK(!strcmp(got(), "120"));
    none(); CHECK(!strcmp(got(), ""));
    one(1, 0.97f, 0.5f); on_frame(dev, &(Contact){1, true, false, 0.97f, 0.6f}, 1); none();
    CHECK(!strcmp(got(), "120"));  // a finger that turns out to be a palm commits nothing
    on_frame(dev, &(Contact){1, true, false, 0.97f, 0.6f}, 1); none();
    CHECK(!strcmp(got(), ""));
    g_live = g_focus = true;
    for (int i = 0; i < 50; i++) one(1, 0.5f, 0.5f);
    none();
    CHECK(strlen(got()) <= 4);  // drawing the finger is rationed
    g_live = g_focus = false;
    for (int i = 0; i < 1000; i++) one(1, 0.97f, 0.5f);
    none();
    CHECK(strlen(got()) == RING);
    g_locked = true; one(1, 0.97f, 0.5f); none(); CHECK(!strcmp(got(), "") && !listening_wanted()); g_locked = false;
    CHECK(listening_wanted());
    eg_bands(0, 0, 0, 0, 0); CHECK(!listening_wanted());
    eg_corners(1, 0.13f, 0.21f); CHECK(listening_wanted() && in_corner(0.05f, 0.95f) && !in_corner(0.95f, 0.95f)); eg_corners(0, 0, 0);
}

// One moment may arrive in one report or in several.
static void reports(void) {
    Contact a = {1, true, true, 0.97f, 0.5f}, b = {2, true, true, 0.5f, 0.5f}, up = {1, false, true, 0.97f, 0.5f};
    eg_bands(0.09f, 0.09f, 0, 0, 0);
    on_report(dev, &a, 1, 1); CHECK(!strcmp(got(), "1"));
    on_report(dev, &a, 1, 2); CHECK(!strcmp(got(), ""));  // waits for the other finger
    on_report(dev, &b, 1, 0); CHECK(!strcmp(got(), "2"));
    on_report(dev, &up, 1, 1); CHECK(!strcmp(got(), "0"));
    on_report(dev, (Contact[]){a, b, b, b, b}, 5, 1); CHECK(!strcmp(got(), "1"));  // unused places in a report are not fingers
    on_report(dev, &a, 1, 0); CHECK(!strcmp(got(), ""));  // the rest of a moment nobody began
    on_report(dev, &up, 1, 1); got();
    CHECK(share(0, 0, 1000) == 0 && share(1000, 0, 1000) == 1 && share(5000, 0, 1000) == 1 && share(250, 0, 1000) == 0.25f);
}

static void words(void) {
    uint8_t out[64];
    CHECK(!wide((const uint8_t *)"\xff", 1) && !wide((const uint8_t *)"a\0b", 3));
    wchar_t *w = wide((const uint8_t *)"caf\xc3\xa9", 5);
    CHECK(w && !wcscmp(w, L"caf\u00e9") && give(w, out, sizeof out) == 5 && !memcmp(out, "caf\xc3\xa9", 5) && give(w, out, 4) == 0);
    free(w);
    CHECK(give_id(L"C:\\Program Files\\X\\Chrome.EXE", out, sizeof out) == 10 && !memcmp(out, "chrome.exe", 10));
    int up = 0;
    for (int i = 0; i < 64; i++) up += volume_presses(1);
    CHECK(up == 50);  // a whole slide is the whole range
    for (int i = 0; i < 64; i++) up += volume_presses(-1);
    CHECK(up == 0);
}

static void opening(void) {
    const char *no[] = {"https://example.com", "\\\\server\\share\\x.exe", "notepad.exe", "C:\\no\\such\\file.exe", "shell:startup", "", "C:", "/c/x"};
    for (size_t i = 0; i < COUNT(no); i++) CHECK(!eg_open((const uint8_t *)no[i], strlen(no[i])));
    static uint8_t px[96 * 96 * 4];
    const char *app = "C:\\Windows\\System32\\notepad.exe";
    CHECK(!eg_icon((const uint8_t *)app, strlen(app), 96, px, 10));  // no room for it
    printf("icon of notepad: %s\n", eg_icon((const uint8_t *)app, strlen(app), 96, px, sizeof px) ? "drawn" : "none");
    App a; wcscpy_s(a.path, COUNT(a.path), L"C:\\Windows\\System32\\notepad.exe"); name_app(&a);
    CHECK(a.name[0]);
    float x, y, w, h;
    eg_screen(&x, &y, &w, &h);
    CHECK(w > 100 && h > 100);
}

// Two copies of Eave would each act on every slide.
static void starting(void) {
    CHECK(eg_start() == 0 && g_wnd);
    CHECK(FindWindowW(WND_CLASS, NULL) == g_wnd);
    eg_bands(0.09f, 0.09f, 0, 0, 0);
    printf("listening: %d, touchpads: %u\n", g_listening, eg_devices());
    eg_bands(0, 0, 0, 0, 0);
    CHECK(!g_listening);
}

int main(void) {
    touches(); reports(); words(); opening(); starting();
    if (bad) printf("native: %d failed\n", bad); else printf("native: all passed\n");
    return bad != 0;
}
