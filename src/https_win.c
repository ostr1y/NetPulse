// WinHTTP HEAD binding. One worker per request, one outstanding request per UI.
// The worker owns the session. No pointers into Blood memory survive an FFI call.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winhttp.h>
#include <stdint.h>

typedef struct { uint32_t error, ms, status; } HeadResult;
static HeadResult completed;
static HANDLE worker;

static DWORD WINAPI head_worker(void *unused) {
    (void)unused;
    HeadResult result = {0};
    DWORD disabled = WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES |
                     WINHTTP_DISABLE_AUTHENTICATION;
    DWORD status = 0, size = sizeof status;
    LARGE_INTEGER begin, end, freq;
    HINTERNET connection = NULL, request = NULL;
    HINTERNET session = WinHttpOpen(L"NetPulse", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
                                    NULL, NULL, 0);
    if (!session || !WinHttpSetTimeouts(session, 3000, 3000, 3000, 3000)) goto fail;
    connection = WinHttpConnect(session, L"1.1.1.1", INTERNET_DEFAULT_HTTPS_PORT, 0);
    if (!connection) goto fail;
    request = WinHttpOpenRequest(connection, L"HEAD", L"/", NULL, NULL, NULL,
                                 WINHTTP_FLAG_SECURE);
    if (!request || !WinHttpSetOption(request, WINHTTP_OPTION_DISABLE_FEATURE,
                                      &disabled, sizeof disabled)) goto fail;
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&begin);
    if (!WinHttpSendRequest(request, NULL, 0, NULL, 0, 0, 0) ||
        !WinHttpReceiveResponse(request, NULL)) goto fail;
    QueryPerformanceCounter(&end);
    if (!WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                             NULL, &status, &size, NULL)) goto fail;
    result.status = status;
    result.ms = (uint32_t)(((end.QuadPart - begin.QuadPart) * 1000 + freq.QuadPart/2) / freq.QuadPart);
    goto done;
fail:
    result.error = GetLastError();
    if (!result.error) result.error = ERROR_GEN_FAILURE;
done:
    if (request) WinHttpCloseHandle(request);
    if (connection) WinHttpCloseHandle(connection);
    if (session) WinHttpCloseHandle(session);
    completed = result;
    return 0;
}

uint32_t np_head_start(void) {
    if (worker) return ERROR_BUSY;
    worker = CreateThread(NULL, 0, head_worker, NULL, 0, NULL);
    return worker ? 0 : GetLastError();
}

uint32_t np_head_poll(HeadResult *out) {
    if (!worker) { out->error = ERROR_INVALID_HANDLE; return 1; }
    DWORD state = WaitForSingleObject(worker, 0);
    if (state == WAIT_TIMEOUT) return 0;
    if (state == WAIT_OBJECT_0) *out = completed;
    else out->error = GetLastError();
    CloseHandle(worker);
    worker = NULL;
    return 1;
}

// User-initiated throughput check. No system or user data in the upload.
typedef struct { uint32_t down, up, error; } Rate;
static Rate rate;
static HANDLE rate_thread;
static volatile LONG rate_stop;
int np_rate_cancel(void) { InterlockedExchange(&rate_stop,1); return 1; }
static int cancelled(void) { return InterlockedCompareExchange(&rate_stop,0,0)!=0; }

static DWORD transfer(HINTERNET conn, int upload) {
    if (cancelled()) return 0;
    DWORD length = upload ? 1000000 : 10485760, bytes = 0, status = 0, size = sizeof status;
    DWORD disable = WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_AUTHENTICATION;
    BYTE buffer[32768] = {0};
    HINTERNET req = WinHttpOpenRequest(conn, upload ? L"POST" : L"GET",
        upload ? L"/backend/empty.php" : L"/backend/garbage.php?ckSize=10", NULL,NULL,NULL,
        WINHTTP_FLAG_SECURE | WINHTTP_FLAG_REFRESH);
    if (!req) return 0;
    DWORD result = 0;
    ULONGLONG start = GetTickCount64();
    if (!WinHttpSetOption(req,WINHTTP_OPTION_DISABLE_FEATURE,&disable,sizeof disable) ||
        !WinHttpSendRequest(req,NULL,0,NULL,0,upload ? length : 0,0)) goto done;
    while (upload && bytes < length) {
        DWORD count = 0, chunk = min(length-bytes,sizeof buffer);
        if (cancelled() || GetTickCount64()-start > 30000 || !WinHttpWriteData(req,buffer,chunk,&count) || !count) goto done;
        bytes += count;
    }
    if (cancelled() || !WinHttpReceiveResponse(req,NULL) ||
        !WinHttpQueryHeaders(req,WINHTTP_QUERY_STATUS_CODE|WINHTTP_QUERY_FLAG_NUMBER,NULL,&status,&size,NULL)
        || status != 200) goto done;
    while (!upload && bytes < length) {
        DWORD count = 0;
        if (cancelled() || GetTickCount64()-start > 30000 ||
            !WinHttpReadData(req,buffer,min(length-bytes,sizeof buffer),&count) || !count) goto done;
        bytes += count;
    }
    ULONGLONG ms = GetTickCount64()-start;
    if (ms && bytes == length) result = (DWORD)((8ULL*bytes + ms/2)/ms);
done:
    WinHttpCloseHandle(req);
    return result;
}

static DWORD WINAPI rate_worker(void *unused) {
    (void)unused;
    HINTERNET session = WinHttpOpen(L"NetPulse",WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,NULL,NULL,0);
    if (session) {
        if (WinHttpSetTimeouts(session,5000,5000,5000,5000)) {
            HINTERNET conn = WinHttpConnect(session,L"ams.speedtest.clouvider.net",443,0);
            if (conn) {
                rate.down = transfer(conn,0);
                rate.up = transfer(conn,1);
                WinHttpCloseHandle(conn);
            }
        }
        WinHttpCloseHandle(session);
    }
    rate.error = !rate.down || !rate.up;
    return 0;
}
int np_rate_start(void) {
    if (rate_thread || worker) return 0;
    InterlockedExchange(&rate_stop,0);
    ZeroMemory(&rate,sizeof rate);
    rate_thread = CreateThread(NULL,0,rate_worker,NULL,0,NULL);
    return rate_thread != NULL;
}
int np_rate_poll(Rate *out) {
    if (!rate_thread) { out->error = 1; return 1; }
    if (WaitForSingleObject(rate_thread,0)!=WAIT_OBJECT_0) return 0;
    *out=rate;
    CloseHandle(rate_thread);
    rate_thread=NULL;
    return 1;
}


#include <shlobj.h>
#include <wchar.h>
#include <stdio.h>

// Read version numbers only. Never open a candidate installer or follow a supplied link.
typedef struct { uint32_t nearby, online, source; } ReleaseInfo;
static ReleaseInfo releases;
static HANDLE release_thread;

static DWORD version_number(const WCHAR *text, BOOL package) {
    const WCHAR *p=text;
    if(package){
        if(_wcsnicmp(p,L"NetPulse-TP",11)) return 0;
        p+=11;
    }
    DWORD parts[2]={0};
    for(int i=0;i<2;i++){
        const WCHAR *start=p;
        while(*p>=L'0' && *p<=L'9'){
            if(p-start>=4) return 0;
            parts[i]=parts[i]*10+(*p++-L'0');
        }
        if(p==start || (!i && *p++!=L'.')) return 0;
    }
    if(package){
        if(_wcsicmp(p,L"-Windows-x64.msi") && _wcsicmp(p,L"-Windows-x64-Portable.zip")
            && _wcsicmp(p,L"-Windows-x64.zip")) return 0;
    } else if(*p) return 0;
    return parts[0]*10000+parts[1];
}

static void scan_packages(const WCHAR *dir) {
    WCHAR mask[1024];
    if(!dir || !*dir || wcslen(dir)>970 || dir[0]==L'\\' || dir[1]!=L':') return;
    WCHAR drive[]={dir[0],L':',L'\\',0};
    if(GetDriveTypeW(drive)==DRIVE_REMOTE) return;
    swprintf(mask,1024,L"%ls\\NetPulse-TP*",dir);
    WIN32_FIND_DATAW data;
    HANDLE files=FindFirstFileW(mask,&data);
    if(files==INVALID_HANDLE_VALUE) return;
    do {
        if(data.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT)) continue;
        if(!data.nFileSizeHigh && !data.nFileSizeLow) continue;
        DWORD code=version_number(data.cFileName,TRUE);
        if(code>releases.nearby) releases.nearby=code;
    } while(FindNextFileW(files,&data));
    FindClose(files);
}

// Optional administrator/user supplied HTTPS channel. No built-in public release host.
static DWORD check_channel(WCHAR *url) {
    WCHAR host[256],path[1024],version[32];
    URL_COMPONENTS parts={0};
    parts.dwStructSize=sizeof parts;
    parts.lpszHostName=host; parts.dwHostNameLength=256;
    parts.lpszUrlPath=path; parts.dwUrlPathLength=1024;
    if(_wcsnicmp(url,L"https://",8) || wcspbrk(url,L"@?#\\ \r\n\t") ||
       !WinHttpCrackUrl(url,0,0,&parts) || parts.nScheme!=INTERNET_SCHEME_HTTPS ||
       !parts.dwHostNameLength || parts.nPort!=443 || !parts.dwUrlPathLength) return 0;
    HINTERNET session=WinHttpOpen(L"NetPulse",WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,NULL,NULL,0);
    HINTERNET con=NULL,req=NULL;
    DWORD code=0,status=0,size=sizeof status,n=0,read;
    DWORD flags=WINHTTP_DISABLE_REDIRECTS|WINHTTP_DISABLE_AUTHENTICATION|WINHTTP_DISABLE_COOKIES;
    char body[32];
    if(!session || !WinHttpSetTimeouts(session,4000,4000,4000,4000)) goto done;
    con=WinHttpConnect(session,host,443,0);
    if(!con) goto done;
    req=WinHttpOpenRequest(con,L"GET",path,NULL,NULL,NULL,WINHTTP_FLAG_SECURE|WINHTTP_FLAG_REFRESH);
    if(!req || !WinHttpSetOption(req,WINHTTP_OPTION_DISABLE_FEATURE,&flags,sizeof flags) ||
       !WinHttpSendRequest(req,NULL,0,NULL,0,0,0) || !WinHttpReceiveResponse(req,NULL) ||
       !WinHttpQueryHeaders(req,WINHTTP_QUERY_STATUS_CODE|WINHTTP_QUERY_FLAG_NUMBER,NULL,&status,&size,NULL)
       || status!=200) goto done;
    do {
        if(n>=sizeof body || !WinHttpReadData(req,body+n,sizeof body-n,&read)) goto done;
        n+=read;
    } while(read);
    while(n && (body[n-1]=='\r'||body[n-1]=='\n')) n--;
    for(DWORD i=0;i<n;i++) { if(body[i]<=0) goto done; version[i]=body[i]; }
    version[n]=0;
    code=version_number(version,FALSE);
done:
    if(req) WinHttpCloseHandle(req);
    if(con) WinHttpCloseHandle(con);
    if(session) WinHttpCloseHandle(session);
    return code;
}

static DWORD WINAPI release_worker(void *ignored) {
    (void)ignored;
    WCHAR dir[1024],url[1024];
    DWORD n=GetModuleFileNameW(NULL,dir,1024);
    if(n && n<1024){
        WCHAR *slash=wcsrchr(dir,L'\\');
        if(slash){*slash=0;scan_packages(dir);}
    }
    PWSTR downloads=NULL;
    if(SUCCEEDED(SHGetKnownFolderPath(&FOLDERID_Downloads,KF_FLAG_DONT_VERIFY,NULL,&downloads))){
        scan_packages(downloads);
        CoTaskMemFree(downloads);
    }
    DWORD bytes=sizeof url;
    LSTATUS rc=RegGetValueW(HKEY_CURRENT_USER,L"Software\\NetPulse",L"UpdateURL",RRF_RT_REG_SZ,NULL,url,&bytes);
    if(rc==ERROR_SUCCESS){
        releases.online=check_channel(url);
        releases.source=releases.online?1:2;
    } else if(rc!=ERROR_FILE_NOT_FOUND && rc!=ERROR_PATH_NOT_FOUND) releases.source=2;
    return 0;
}

int np_release_start(void) {
    if(release_thread) return 0;
    ZeroMemory(&releases,sizeof releases);
    release_thread=CreateThread(NULL,0,release_worker,NULL,0,NULL);
    return release_thread!=NULL;
}

int np_release_poll(ReleaseInfo *out) {
    if(!release_thread) return -1;
    if(WaitForSingleObject(release_thread,0)!=WAIT_OBJECT_0) return 0;
    *out=releases;
    CloseHandle(release_thread);
    release_thread=NULL;
    return 1;
}
