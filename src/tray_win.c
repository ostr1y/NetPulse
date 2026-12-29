// Win32 bindings for the single Blood UI window. All calls run on its thread.
#define WIN32_LEAN_AND_MEAN
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <shellapi.h>
#include <commctrl.h>
#include <stdint.h>
#include <commdlg.h>
#include <string.h>

enum { TRAY_EVENT = WM_APP + 211, TRAY_HIDE, ICON_ID = 1 };
static NOTIFYICONDATAW icon;
static UINT taskbar;
static HANDLE saving;
static HWND owner;
static char *snapshot;
static int report;

// The UI test harness runs without reading or changing the user's preferences.
static int isolated(void) {
#ifdef NETPULSE_DPI_TEST
    return 1;
#else
    return GetEnvironmentVariableW(L"NETPULSE_TEST_DEFAULTS", NULL, 0) != 0;
#endif
}

int np_settings(int value) {
    if (isolated()) return value < 0 ? 0 : value;
    const WCHAR *path = L"Software\\NetPulse";
    DWORD data = 0, size = sizeof data;
    if (value < 0) {
        LSTATUS rc = RegGetValueW(HKEY_CURRENT_USER, path, L"PreferencesV1",
            RRF_RT_REG_DWORD, NULL, &data, &size);
        if (rc == ERROR_FILE_NOT_FOUND || rc == ERROR_PATH_NOT_FOUND) return 0;
        return rc == ERROR_SUCCESS && data < 144 ? (int)data : -1;
    }
    data = (DWORD)value;
    return RegSetKeyValueW(HKEY_CURRENT_USER, path, L"PreferencesV1",
        REG_DWORD, &data, sizeof data) == ERROR_SUCCESS ? value : -1;
}

// Query with -1. Only change an entry owned by this exact executable.
int np_startup(int action) {
    if (isolated()) return action < 0 ? 0 : -1;
    const WCHAR *path = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
    WCHAR command[261] = {L'"'}, found[261] = {0};
    DWORD n = GetModuleFileNameW(NULL, command + 1, 259);
    if (!n || n >= 259) return -1;
    command[n+1] = L'"';
    DWORD size = sizeof found;
    LSTATUS rc = RegGetValueW(HKEY_CURRENT_USER, path, L"NetPulse",
        RRF_RT_REG_SZ, NULL, found, &size);
    int exists = rc == ERROR_SUCCESS;
    if (exists ? lstrcmpiW(found, command) != 0 :
        (rc != ERROR_FILE_NOT_FOUND && rc != ERROR_PATH_NOT_FOUND)) return -1;
    if (action < 0 || action == exists) return exists;
    if (action == 1)
        rc = RegSetKeyValueW(HKEY_CURRENT_USER, path, L"NetPulse", REG_SZ,
                             command, (n+3)*sizeof(WCHAR));
    else
        rc = RegDeleteKeyValueW(HKEY_CURRENT_USER, path, L"NetPulse");
    return rc == ERROR_SUCCESS ? action : -1;
}

static DWORD WINAPI save_worker(void *arg) {
    (void)arg;
    WCHAR name[1024];
    lstrcpyW(name, report==2 ? L"NetPulse-report.txt" : report ? L"NetPulse-interruptions.csv" : L"NetPulse-checks.csv");
    OPENFILENAMEW dialog = {0};
    dialog.lStructSize = sizeof dialog;
    dialog.hwndOwner = owner;
    dialog.lpstrFilter = report==2 ? L"Text (*.txt)\0*.txt\0" : L"CSV (*.csv)\0*.csv\0";
    dialog.lpstrFile = name;
    dialog.nMaxFile = ARRAYSIZE(name);
    dialog.lpstrDefExt = report==2 ? L"txt" : L"csv";
    dialog.Flags = OFN_EXPLORER | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR |
                   OFN_OVERWRITEPROMPT | OFN_DONTADDTORECENT;
    DWORD result = 0;
    if (GetSaveFileNameW(&dialog)) {
        result = 3;
        // Stage in the destination directory so a failed write preserves the original.
        WCHAR tmp[1100];
        lstrcpyW(tmp, name);
        lstrcatW(tmp, L".netpulse.tmp");
        HANDLE file = CreateFileW(tmp, GENERIC_WRITE, 0, NULL, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
        if (file != INVALID_HANDLE_VALUE) {
            DWORD size = (DWORD)strlen(snapshot), written = 0;
            BOOL ok = WriteFile(file, snapshot, size, &written, NULL) && written == size;
            if (!CloseHandle(file)) ok = FALSE;
            if (ok && MoveFileExW(tmp, name, MOVEFILE_REPLACE_EXISTING)) result = 1;
            else DeleteFileW(tmp);
        }
    } else if (CommDlgExtendedError()) result = 3;
    HeapFree(GetProcessHeap(), 0, snapshot);
    return result;
}

int32_t np_save_csv(const char *data, int32_t events) {
    if (saving || !data) return -1;
    size_t n = strlen(data);
    snapshot = HeapAlloc(GetProcessHeap(), 0, n + 4);
    if (!snapshot) return -1;
    memcpy(snapshot, "\xef\xbb\xbf", 3);
    memcpy(snapshot + 3, data, n + 1);
    owner = icon.hWnd;
    report = events;
    saving = CreateThread(NULL, 0, save_worker, NULL, 0, NULL);
    if (!saving) { HeapFree(GetProcessHeap(), 0, snapshot); return -1; }
    return 2;
}

int32_t np_save_result(void) {
    if (!saving) return -1;
    if (WaitForSingleObject(saving, 0) == WAIT_TIMEOUT) return 2;
    DWORD code = 3;
    GetExitCodeThread(saving, &code);
    CloseHandle(saving);
    saving = NULL;
    return code <= 1 ? (int32_t)code : -1;
}
static BOOL installed, background, hiding;
int32_t np_tray_hidden(void) {
    return installed && icon.hWnd && !IsWindowVisible(icon.hWnd);
}
static WCHAR open_label[48], exit_label[48];

static void wide(WCHAR *dst, int capacity, const char *src) {
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, src, -1, dst, capacity))
        dst[0] = 0;
}

static BOOL CALLBACK find_window(HWND w, LPARAM data) {
    WCHAR name[64];
    if (GetWindowTextW(w, name, 64) && wcsncmp(name, L"NetPulse ", 9) == 0) {
        *(HWND *)data = w;
        return FALSE;
    }
    return TRUE;
}

static HICON title_icon;
static HICON pulse_tile(int n, BOOL light) {
    BYTE mask[512] = {0};
    DWORD pixels[64*64];
    const int x[] = {2,6,8,10,12,14};
    const int y[] = {8,8,3,13,8,8};
    for(int j=0;j<n;j++) for(int i=0;i<n;i++) {
        int hits=0, inside=0;
        for(int k=0;k<16;k++) {
            double u=(i*4+k%4+0.5)*4/n, v=(j*4+k/4+0.5)*4/n;
            double dx=u<4?4-u:u>12?u-12:0, dy=v<4?4-v:v>12?v-12:0;
            if(dx*dx+dy*dy>16) continue;
            inside++;
            for(int l=0;l<5;l++) {
                double a=x[l+1]-x[l], b=y[l+1]-y[l];
                double t=((u-x[l])*a+(v-y[l])*b)/(a*a+b*b);
                t=t<0?0:t>1?1:t;
                dx=u-x[l]-a*t; dy=v-y[l]-b*t;
                if(dx*dx+dy*dy<0.57) {hits++;break;}
            }
        }
        DWORD color=(DWORD)(inside*255/16)<<24;
        for(int shift=0;shift<24;shift+=8) {
            int fg=((light?0xffffff:0x091c39)>>shift)&255;
            int bg=((light?0x195ac8:0x91bcff)>>shift)&255;
            color|=(DWORD)((hits*fg+(inside-hits)*bg)/16)<<shift;
        }
        pixels[j*n+i]=color;
    }
    return CreateIcon(GetModuleHandleW(NULL),n,n,1,32,mask,(BYTE*)pixels);
}

static HICON pulse_icon(void) { return pulse_tile(16,TRUE); }

int32_t np_caption(int32_t light) {
    HWND w=icon.hWnd;
    if(!w) return 0;
    int size=MulDiv(16,GetDpiForWindow(w),96);
    HICON next=pulse_tile(max(16,min(64,size)),light);
    if(next) {
        SendMessageW(w,WM_SETICON,ICON_SMALL,(LPARAM)next);
        if(title_icon) DestroyIcon(title_icon);
        title_icon=next;
    }
    HIGHCONTRASTW hc={sizeof hc};
    BOOL contrast=SystemParametersInfoW(SPI_GETHIGHCONTRAST,sizeof hc,&hc,0) && (hc.dwFlags&HCF_HIGHCONTRASTON);
    HMODULE lib=LoadLibraryExW(L"dwmapi.dll",NULL,LOAD_LIBRARY_SEARCH_SYSTEM32);
    if(!lib) return 0;
    typedef HRESULT (WINAPI *SetAttr)(HWND,DWORD,LPCVOID,DWORD);
    SetAttr set=(SetAttr)GetProcAddress(lib,"DwmSetWindowAttribute");
    if(set) {
        BOOL dark=!light && !contrast;
        COLORREF bg=contrast?0xffffffff:(light?RGB(239,243,250):RGB(20,31,49));
        COLORREF fg=contrast?0xffffffff:(light?RGB(20,32,57):RGB(240,245,255));
        COLORREF edge=contrast?0xffffffff:(light?RGB(198,213,234):RGB(43,64,95));
        if(FAILED(set(w,20,&dark,sizeof dark))) set(w,19,&dark,sizeof dark);
        set(w,35,&bg,sizeof bg);
        set(w,36,&fg,sizeof fg);
        set(w,34,&edge,sizeof edge);
    }
    FreeLibrary(lib);
    RedrawWindow(w,NULL,NULL,RDW_FRAME|RDW_INVALIDATE);
    return 1;
}

static BOOL publish(void) {
    icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    if (installed && Shell_NotifyIconW(NIM_MODIFY, &icon)) return TRUE;
    installed = Shell_NotifyIconW(NIM_ADD, &icon);
    return installed;
}

static void restore(HWND w) {
    ShowWindow(w, IsIconic(w) ? SW_RESTORE : SW_SHOW);
    SetForegroundWindow(w);
}

static LRESULT CALLBACK tray_proc(HWND w, UINT m, WPARAM wp, LPARAM lp,
                                  UINT_PTR id, DWORD_PTR data) {
    (void)data;
#ifdef NETPULSE_DPI_TEST
    // Exercise Blood's DPI transition without changing the desktop settings.
    if (m == WM_APP + 310 && (wp == 96 || wp == 120 || wp == 144))
        return DefSubclassProc(w, WM_DPICHANGED, MAKELONG(wp, wp), 0);
#endif
    if (taskbar && m == taskbar) {
        installed = FALSE;
        if (!publish() && !IsWindowVisible(w)) restore(w);
        return 0;
    }
    if (m == WM_SIZE && wp == SIZE_MINIMIZED && background && installed)
        PostMessageW(w, TRAY_HIDE, 0, 0);
    // The pinned UI host disables its timer ticks on WM_SHOWWINDOW(FALSE).
    // Preserve the minimized timer state only for our own hide operation.
    if (hiding && m == WM_SHOWWINDOW && !wp && !lp)
        return DefWindowProcW(w, m, wp, lp);
    if (m == TRAY_HIDE) {
        if (background && installed && IsIconic(w) && publish()) {
            hiding = TRUE;
            ShowWindow(w, SW_HIDE);
            hiding = FALSE;
        }
        return 0;
    }
    if (m == TRAY_EVENT && wp == ICON_ID) {
        if (lp == WM_LBUTTONUP || lp == NIN_BALLOONUSERCLICK || lp == NIN_KEYSELECT) {
            restore(w);
        } else if (lp == WM_RBUTTONUP || lp == WM_CONTEXTMENU) {
            POINT pt;
            if (!GetCursorPos(&pt)) return 0;
            HMENU menu = CreatePopupMenu();
            if (!menu) return 0;
            AppendMenuW(menu, MF_STRING, 1, open_label);
            AppendMenuW(menu, MF_STRING, 2, exit_label);
            SetForegroundWindow(w);
            UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                                      pt.x, pt.y, 0, w, NULL);
            DestroyMenu(menu);
            PostMessageW(w, WM_NULL, 0, 0);
            if (cmd == 1) restore(w);
            if (cmd == 2) PostMessageW(w, WM_CLOSE, 0, 0);
        }
        return 0;
    }
    if (m == WM_NCDESTROY) {
        RemoveWindowSubclass(w, tray_proc, id);
        Shell_NotifyIconW(NIM_DELETE, &icon);
        if(title_icon) { DestroyIcon(title_icon); title_icon=NULL; }
        DestroyIcon(icon.hIcon);
        icon.hWnd = NULL;
        installed = FALSE;
    }
    return DefSubclassProc(w, m, wp, lp);
}

int32_t np_tray_sync(int32_t running, const char *tip, const char *open, const char *quit) {
    if (!icon.hWnd) {
        HWND w = NULL;
        EnumThreadWindows(GetCurrentThreadId(), find_window, (LPARAM)&w);
        if (!w) return 0;
        HICON image = pulse_icon();
        if (!image) return 0;
        if (!SetWindowSubclass(w, tray_proc, 1, 0)) {
            DestroyIcon(image);
            return 0;
        }
        taskbar = RegisterWindowMessageW(L"TaskbarCreated");
        icon.cbSize = sizeof icon;
        icon.hWnd = w;
        icon.uID = ICON_ID;
        icon.hIcon = image;
        icon.uCallbackMessage = TRAY_EVENT;
    }
    background = running != 0;
    wide(icon.szTip, 128, tip);
    wide(open_label, 48, open);
    wide(exit_label, 48, quit);
    if (publish()) return 1;
    if (!IsWindowVisible(icon.hWnd)) restore(icon.hWnd);
    return 0;
}

int32_t np_tray_notify(int32_t warning, const char *message) {
    if (!installed) return 0;
    NOTIFYICONDATAW n = icon;
    n.uFlags = NIF_INFO;
    n.dwInfoFlags = (warning ? NIIF_WARNING : NIIF_INFO) | NIIF_RESPECT_QUIET_TIME;
    wide(n.szInfoTitle, 64, "NetPulse");
    wide(n.szInfo, 256, message);
    return Shell_NotifyIconW(NIM_MODIFY, &n);
}



// Rolling calendar totals only. A date ordinal avoids DST and month boundaries.
typedef struct { uint64_t day, replies, misses, errors; } Day;
typedef struct { uint64_t replies, misses, errors, days; } Totals;
static Day scratch[30];
static uint64_t today(void) {
    SYSTEMTIME t;
    FILETIME ft;
    GetLocalTime(&t);
    if (!SystemTimeToFileTime(&t,&ft)) return 0;
    return (((uint64_t)ft.dwHighDateTime<<32)|ft.dwLowDateTime)/864000000000ULL;
}
int np_calendar(int action, Totals *out) {
    const WCHAR *key = L"Software\\NetPulse";
    const WCHAR *name = L"CalendarV1";
    HANDLE lock = CreateMutexW(NULL,FALSE,L"Local\\NetPulse.CalendarV1");
    if (!lock) return 0;
    DWORD status = WaitForSingleObject(lock,50);
    if (status != WAIT_OBJECT_0 && status != WAIT_ABANDONED) { CloseHandle(lock); return 0; }
    int ok=0, test=isolated();
    Day data[30]={0};
    uint64_t now=today();
    if (!now) goto done;
    if (action == -1) {
        if (test) { ZeroMemory(scratch,sizeof scratch); ok=1; }
        else {
            LSTATUS rc=RegDeleteKeyValueW(HKEY_CURRENT_USER,key,name);
            ok=rc==ERROR_SUCCESS || rc==ERROR_FILE_NOT_FOUND || rc==ERROR_PATH_NOT_FOUND;
        }
        goto done;
    }
    DWORD size=sizeof data;
    if (test) CopyMemory(data,scratch,size);
    else {
        LSTATUS rc=RegGetValueW(HKEY_CURRENT_USER,key,name,RRF_RT_REG_BINARY,NULL,data,&size);
        if (rc!=ERROR_FILE_NOT_FOUND && rc!=ERROR_PATH_NOT_FOUND && (rc!=ERROR_SUCCESS || size!=sizeof data)) goto done;
    }
    int changed=0;
    for(int i=0;i<30;i++){
        Day *d=&data[i];
        if (!d->day) continue;
        if (d->day>now || now-d->day>=30) { ZeroMemory(d,sizeof *d); changed=1; continue; }
        if (action>0 && now-d->day<(unsigned)action) {
            out->replies+=d->replies;
            out->misses+=d->misses;
            out->errors+=d->errors;
            out->days++;
        }
    }
    if(action==0){
        Day *d=&data[now%30];
        d->day=now;
        d->replies+=out->replies;
        d->misses+=out->misses;
        d->errors+=out->errors;
        changed=1;
    }
    if (!changed) ok=1;
    else if(test){ CopyMemory(scratch,data,sizeof data); ok=1; }
    else ok=RegSetKeyValueW(HKEY_CURRENT_USER,key,name,REG_BINARY,data,sizeof data)==ERROR_SUCCESS;
done:
    ReleaseMutex(lock);
    CloseHandle(lock);
    return ok;
}


typedef struct { DWORD ips[8], ids[8]; } FavoriteList;
int np_favorites(int write, FavoriteList *data) {
    if(isolated()) return 1;
    const WCHAR *key=L"Software\\NetPulse", *name=L"FavoritesV1";
    if(write) return RegSetKeyValueW(HKEY_CURRENT_USER,key,name,REG_BINARY,data,sizeof *data)==ERROR_SUCCESS;
    FavoriteList temp={0};
    DWORD bytes=sizeof temp;
    LSTATUS rc=RegGetValueW(HKEY_CURRENT_USER,key,name,RRF_RT_REG_BINARY,NULL,&temp,&bytes);
    if(rc==ERROR_FILE_NOT_FOUND || rc==ERROR_PATH_NOT_FOUND) return 1;
    if(rc!=ERROR_SUCCESS || bytes!=sizeof temp) return 0;
    for(int i=0;i<8;i++) {
        DWORD ip=temp.ips[i];
        if(temp.ids[i]>30 || (ip && (!(ip&255) || (ip&255)>=224 || (ip>>24)==255))) return 0;
    }
    *data=temp;
    return 1;
}

uint64_t np_clock(void) {
    SYSTEMTIME t;
    GetLocalTime(&t);
    return ((((uint64_t)t.wYear*100+t.wMonth)*100+t.wDay)*100+t.wHour)*100+t.wMinute;
}

// Independent, non-activating top-level window. No game hooks or capture.
static HWND hud_window;
static WCHAR hud_line[180];
static LRESULT CALLBACK hud_proc(HWND w, UINT m, WPARAM wp, LPARAM lp){
    if(m==WM_NCHITTEST){
        RECT r;
        GetWindowRect(w,&r);
        return (short)LOWORD(lp) >= r.right-(r.bottom-r.top) ? HTCLIENT : HTCAPTION;
    }
    if(m==WM_LBUTTONUP || m==WM_CLOSE){ DestroyWindow(w); return 0; }
    if(m==WM_NCDESTROY) hud_window=NULL;
    if(m==WM_DPICHANGED){
        RECT *bounds=(RECT*)lp;
        SetWindowPos(w,NULL,bounds->left,bounds->top,bounds->right-bounds->left,bounds->bottom-bounds->top,SWP_NOACTIVATE|SWP_NOZORDER);
        return 0;
    }
    if(m==WM_PAINT){
        PAINTSTRUCT ps;
        HDC dc=BeginPaint(w,&ps);
        RECT r; GetClientRect(w,&r);
        int h=r.bottom;
        SetDCBrushColor(dc,RGB(18,38,45));
        FillRect(dc,&r,(HBRUSH)GetStockObject(DC_BRUSH));
        HFONT font=CreateFontW(-h*37/100,0,0,0,FW_SEMIBOLD,FALSE,FALSE,FALSE,DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS,CLIP_DEFAULT_PRECIS,CLEARTYPE_QUALITY,DEFAULT_PITCH,L"Segoe UI");
        HGDIOBJ old=SelectObject(dc,font);
        SetBkMode(dc,TRANSPARENT);
        SetTextColor(dc,RGB(95,230,201));
        RECT label={h/3,0,r.right-h,h};
        DrawTextW(dc,hud_line,-1,&label,DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
        r.left=r.right-h;
        SetTextColor(dc,RGB(230,240,240));
        DrawTextW(dc,L"\x00d7",-1,&r,DT_CENTER|DT_SINGLELINE|DT_VCENTER);
        SelectObject(dc,old); DeleteObject(font);
        EndPaint(w,&ps);
        return 0;
    }
    return DefWindowProcW(w,m,wp,lp);
}

int np_hud(int action,const char *data){
    if(action==-1) return hud_window!=NULL;
    if(action==0) { if(hud_window) DestroyWindow(hud_window); return 0; }
    if(!hud_window && action==1){
        WNDCLASSW wc={0};
        wc.hInstance=GetModuleHandleW(NULL);
        wc.lpszClassName=L"NetPulse.Status";
        wc.hCursor=LoadCursorW(NULL,IDC_ARROW);
        wc.lpfnWndProc=hud_proc;
        if(!RegisterClassW(&wc) && GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) return -1;
        MONITORINFO mi={sizeof mi};
        if(!GetMonitorInfoW(MonitorFromWindow(icon.hWnd,MONITOR_DEFAULTTOPRIMARY),&mi)) return -1;
        UINT dpi=GetDpiForWindow(icon.hWnd);
        if(!dpi) dpi=96;
        int width=MulDiv(368,dpi,96),height=MulDiv(44,dpi,96);
        hud_window=CreateWindowExW(WS_EX_TOOLWINDOW|WS_EX_TOPMOST|WS_EX_NOACTIVATE,
            wc.lpszClassName,L"NetPulse mini",WS_POPUP,mi.rcWork.right-width-18,mi.rcWork.top+18,
            width,height,NULL,NULL,wc.hInstance,NULL);
        if(!hud_window) return -1;
    }
    if(!hud_window) return 0;
    WCHAR next[180]={0};
    wide(next,180,data);
    if(lstrcmpW(next,hud_line)!=0){
        lstrcpynW(hud_line,next,180);
        InvalidateRect(hud_window,NULL,FALSE);
    }
    if(!IsWindowVisible(hud_window)) ShowWindow(hud_window,SW_SHOWNOACTIVATE);
    return 1;
}
