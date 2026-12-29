#define WIN32_LEAN_AND_MEAN
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <stdio.h>
static HKEY test_key;
static int run(void);
int main(void) {
    WCHAR path[100];
    swprintf_s(path,100,L"Software\\NetPulseTest-%lu-%llu",GetCurrentProcessId(),GetTickCount64());
    DWORD disposition;
    if(RegCreateKeyExW(HKEY_CURRENT_USER,path,0,NULL,0,KEY_ALL_ACCESS,NULL,
                      &test_key,&disposition) || disposition!=REG_CREATED_NEW_KEY) return 1;
    int error=run();
    RegCloseKey(test_key);
    if(RegDeleteTreeW(HKEY_CURRENT_USER,path)) return 2;
    printf("Preferences test result %d\n",error);
    return error;
}
// Compile the production binding against a disposable root, never the actual Run key.
#undef HKEY_CURRENT_USER
#define HKEY_CURRENT_USER test_key
static WORD calendar_day=1;
static void fake_clock(SYSTEMTIME *time) {
    SYSTEMTIME value={2026,1,0,calendar_day,12,0,0,0};
    *time=value;
}
#define GetLocalTime fake_clock
#include "../src/tray_win.c"
static int run(void) {
    for(calendar_day=1;calendar_day<=31;calendar_day++){
        Totals input={2,1,3,0};
        if(!np_calendar(0,&input)) return 10;
    }
    calendar_day=31;
    int periods[]={1,7,30};
    for(int i=0;i<3;i++) {
        Totals out={0};
        int days=periods[i];
        if(!np_calendar(days,&out) || out.days!=days || out.replies!=2*days ||
           out.misses!=days || out.errors!=3*days) return 11;
    }
    FavoriteList before={{0x0100007f},{13}},after={0};
    if(!np_favorites(1,&before) || !np_favorites(0,&after) ||
       after.ips[0]!=before.ips[0] || after.ids[0]!=13) return 13;
    Totals empty={0};
    if(!np_calendar(-1,&empty) || !np_calendar(30,&empty) || empty.days) return 12;
    if(np_settings(-1)!=0 || np_startup(-1)!=0) return 3;
    for(int i=0;i<144;i++) if(np_settings(i)!=i || np_settings(-1)!=i) return 4;
    if(np_settings(144)!=144 || np_settings(-1)!=-1) return 5;
    if(np_startup(1)!=1 || np_startup(-1)!=1) return 6;
    if(np_startup(0)!=0 || np_startup(-1)!=0) return 7;
    const WCHAR *other=L"\"C:\\Other\\NetPulse.exe\"";
    if(RegSetKeyValueW(test_key,L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
       L"NetPulse",REG_SZ,other,(lstrlenW(other)+1)*sizeof(WCHAR))) return 8;
    return np_startup(0)==-1 && np_startup(1)==-1 && np_startup(-1)==-1 ? 0 : 9;
}
