#include "../src/https_win.c"
int main(void) {
    if(version_number(L"02.14",FALSE)!=20014) return 1;
    if(version_number(L"02.15",FALSE)!=20015) return 2;
    if(version_number(L"02.15.exe",FALSE) || version_number(L"2.",FALSE) ||
       version_number(L"02.12345",FALSE) || version_number(L"2.-1",FALSE)) return 3;
    if(version_number(L"NetPulse-TP02.15-Windows-x64-Portable.zip",TRUE)!=20015 ||
       version_number(L"NetPulse-TP03.01-Windows-x64.msi",TRUE)!=30001 ||
       version_number(L"NetPulse-TP02.15-Windows-x64.zip",TRUE)!=20015) return 4;
    if(version_number(L"NetPulse-TP02.15-Windows-x64.msi.exe",TRUE)) return 5;
    if(check_channel(L"http://example.invalid/ver") ||
       check_channel(L"https://name@example.invalid/v") ||
       check_channel(L"https://example.invalid/v?test")) return 6;
    puts("PASS release parser and channel restrictions");
    return 0;
}
