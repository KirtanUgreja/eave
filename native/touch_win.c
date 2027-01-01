// Slides a pretend finger over the test build of Eave while it runs, and counts the keys that come out of it.
// windows/test.sh runs this beside the app. It is no part of Eave.
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

enum { TEST_TOUCH = WM_APP + 4 };
static int ups, downs, rights, lefts, others;
static HWND eave;

static LRESULT CALLBACK on_key(int code, WPARAM w, LPARAM l) {
    if (code == HC_ACTION && (w == WM_KEYDOWN || w == WM_SYSKEYDOWN)) switch (((KBDLLHOOKSTRUCT *)l)->vkCode) {
        case VK_VOLUME_UP: ups++; break; case VK_VOLUME_DOWN: downs++; break;
        case VK_RIGHT: rights++; break; case VK_LEFT: lefts++; break; default: others++;
    }
    return CallNextHookEx(NULL, code, w, l);
}

static void wait_ms(DWORD ms) {
    DWORD end = GetTickCount() + ms;
    MSG m;
    for (;;) {
        while (PeekMessageW(&m, NULL, 0, 0, PM_REMOVE)) DispatchMessageW(&m);
        LONG left = (LONG)(end - GetTickCount());
        if (left <= 0) return;
        MsgWaitForMultipleObjects(0, NULL, FALSE, (DWORD)left, QS_ALLINPUT);
    }
}

static void touch(int fingers, double x, double y) { PostMessageW(eave, TEST_TOUCH, (WPARAM)fingers, MAKELPARAM((int)(x * 10000), (int)(y * 10000))); }

static void slide(double x0, double y0, double x1, double y1, int lift) {
    for (int i = 0; i <= 60; i++) { touch(1, x0 + (x1 - x0) * i / 60, y0 + (y1 - y0) * i / 60); wait_ms(16); }
    if (lift) { touch(0, 0, 0); wait_ms(500); }
}

int main(int argc, char **argv) {
    for (int i = 0; i < 100 && !(eave = FindWindowW(L"io.github.kirtanugreja.eave", NULL)); i++) wait_ms(200);
    if (!eave) { puts("FAILED: Eave did not start"); return 1; }
    if (argc > 1 && !strcmp(argv[1], "launcher")) {  // leaves the launcher on screen for a picture
        slide(0.15, 0.96, 0.5, 0.96, 0);
        for (int i = 0; i < atoi(argv[2]) * 20; i++) { touch(1, 0.5, 0.96); wait_ms(50); }
        touch(2, 0.5, 0.96); touch(0, 0, 0);  // a second finger cancels
        wait_ms(300);
        return 0;
    }
    SetWindowsHookExW(WH_KEYBOARD_LL, on_key, GetModuleHandleW(NULL), 0);
    wait_ms(1500);
    POINT before, after;
    SetCursorPos(200, 200); GetCursorPos(&before);
    slide(0.97, 0.2, 0.97, 0.8, 1);
    int up = ups, back = downs;
    slide(0.97, 0.8, 0.97, 0.2, 1);
    int down = downs - back, stray = ups - up;
    GetCursorPos(&after);
    int kept = ups, keptd = downs;
    slide(0.5, 0.2, 0.5, 0.8, 1);
    int middle = ups + downs - kept - keptd;
    RECT clip; GetClipCursor(&clip);
    int free_again = clip.right - clip.left > 100;
    printf("volume: up %d (and %d down), then down %d (and %d up); middle of the pad %d; other keys %d; pointer moved %ld,%ld, free %d\n",
        up, back, down, stray, middle, others, after.x - before.x, after.y - before.y, free_again);
    int ok = up >= 20 && up <= 40 && !back && down >= 20 && down <= 40 && !stray && !middle && before.x == after.x && before.y == after.y && free_again;
    puts(ok ? "slides: passed" : "slides: FAILED");
    return !ok;
}
