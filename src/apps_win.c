#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <tlhelp32.h>
#include <stdlib.h>
#include <stdint.h>

typedef struct { uint32_t pid, tcp, udp, len; unsigned char name[96]; uint64_t rx, tx; } App;
static App *rows;
static DWORD count, capacity, incomplete;
static HANDLE task;
// Set before the worker starts, unchanged until np_apps_poll joins it.
static uint32_t sort_column;

static void add(DWORD pid, int tcp) {
    if (!pid) return;
    DWORD i = 0;
    while (i < count && rows[i].pid != pid) ++i;
    if (i == count) {
        if (count == capacity) {
            DWORD n = capacity ? capacity * 2 : 64;
            App *next = realloc(rows, n * sizeof(App));
            if (!next) { incomplete = 1; return; }
            rows = next;
            capacity = n;
        }
        ZeroMemory(&rows[i], sizeof(App));
        rows[i].pid = pid;
        ++count;
    }
    if (tcp) rows[i].tcp++; else rows[i].udp++;
}

static void collect(ULONG family, int tcp) {
    DWORD size = 0;
    void *buf = NULL;
    for (int retry = 0; retry < 4; ++retry) {
        DWORD rc = tcp ? GetExtendedTcpTable(buf, &size, FALSE, family, TCP_TABLE_OWNER_PID_CONNECTIONS, 0)
                       : GetExtendedUdpTable(buf, &size, FALSE, family, UDP_TABLE_OWNER_PID, 0);
        if (!rc && buf) {
            for (DWORD i = 0; i < *(DWORD *)buf; ++i) {
                if (tcp && family == AF_INET) {
                    MIB_TCPROW_OWNER_PID *r = &((MIB_TCPTABLE_OWNER_PID *)buf)->table[i];
                    if (r->dwState == MIB_TCP_STATE_ESTAB) add(r->dwOwningPid, 1);
                } else if (tcp) {
                    MIB_TCP6ROW_OWNER_PID *r = &((MIB_TCP6TABLE_OWNER_PID *)buf)->table[i];
                    if (r->dwState == MIB_TCP_STATE_ESTAB) add(r->dwOwningPid, 1);
                } else if (family == AF_INET) add(((MIB_UDPTABLE_OWNER_PID *)buf)->table[i].dwOwningPid, 0);
                else add(((MIB_UDP6TABLE_OWNER_PID *)buf)->table[i].dwOwningPid, 0);
            }
            free(buf);
            return;
        }
        if (rc != ERROR_INSUFFICIENT_BUFFER || !size) break;
        free(buf);
        buf = malloc(size);
        if (!buf) break;
    }
    free(buf);
    incomplete = 1;
}

static int order(const void *x, const void *y) {
    const App *a = x, *b = y;
    DWORD left = sort_column == 1 ? a->tcp : sort_column == 2 ? a->udp : a->tcp + a->udp;
    DWORD right = sort_column == 1 ? b->tcp : sort_column == 2 ? b->udp : b->tcp + b->udp;
    if (left != right) return left > right ? -1 : 1;
    return (a->pid > b->pid) - (a->pid < b->pid);
}

static int by_pid(const void *x, const void *y) {
    DWORD a = ((const App *)x)->pid, b = ((const App *)y)->pid;
    return (a > b) - (a < b);
}

static DWORD WINAPI snapshot(void *unused) {
    (void)unused;
    count = incomplete = 0;
    collect(AF_INET, 1); collect(AF_INET6, 1);
    collect(AF_INET, 0); collect(AF_INET6, 0);
    if (!count) return 0;
    qsort(rows, count, sizeof(App), by_pid);
    HANDLE list = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (list != INVALID_HANDLE_VALUE) {
        PROCESSENTRY32W entry = {0};
        entry.dwSize = sizeof entry;
        if (Process32FirstW(list, &entry)) do {
            App key = {0};
            key.pid = entry.th32ProcessID;
            App *found = bsearch(&key, rows, count, sizeof(App), by_pid);
            if (found) {
                DWORD i = (DWORD)(found - rows);
                WCHAR *name = entry.szExeFile;
                if (lstrlenW(name) > 22) {
                    int cut = IS_HIGH_SURROGATE(name[20]) ? 20 : 21;
                    name[cut] = 0x2026; name[cut+1] = 0;
                }
                rows[i].len = WideCharToMultiByte(CP_UTF8, 0, name, lstrlenW(name),
                    (char *)rows[i].name, sizeof rows[i].name, NULL, NULL);
            }
        } while (Process32NextW(list, &entry));
        CloseHandle(list);
    }
    if (count) qsort(rows, count, sizeof(App), order);
    return 0;
}


#include <roapi.h>
#include <windows.networking.connectivity.h>
#include <asyncinfo.h>

typedef __x_ABI_CWindows_CNetworking_CConnectivity_CINetworkInformationStatics NetInfo;
typedef __x_ABI_CWindows_CNetworking_CConnectivity_CIConnectionProfile Profile;
typedef __x_ABI_CWindows_CNetworking_CConnectivity_CIConnectionProfile3 Profile3;
typedef __x_ABI_CWindows_CNetworking_CConnectivity_CIAttributedNetworkUsage Usage;
typedef __FIVectorView_1_Windows__CNetworking__CConnectivity__CAttributedNetworkUsage UsageList;
typedef __FIAsyncOperation_1___FIVectorView_1_Windows__CNetworking__CConnectivity__CAttributedNetworkUsage UsageOp;
#define DROP(p) do { if (p) (p)->lpVtbl->Release(p); } while (0)

static int by_bytes(const void *x, const void *y) {
    const App *a = x, *b = y;
    uint64_t l = sort_column == 1 ? a->rx : sort_column == 2 ? a->tx : a->rx + a->tx;
    uint64_t r = sort_column == 1 ? b->rx : sort_column == 2 ? b->tx : b->rx + b->tx;
    return l == r ? strcmp((const char *)a->name, (const char *)b->name) : (l > r ? -1 : 1);
}

static DWORD WINAPI traffic(void *unused) {
    (void)unused;
    count = 0;
    incomplete = 1;
    if (FAILED(RoInitialize(RO_INIT_MULTITHREADED))) return 0;
    static const GUID net_id = {0x5074f851,0x950d,0x4165,{0x9c,0x15,0x36,0x56,0x19,0x48,0x1e,0xea}};
    static const GUID profile_id = {0x578c2528,0x4cd9,0x4161,{0x80,0x45,0x20,0x1c,0xfd,0x5b,0x11,0x5c}};
    static const GUID async_id = {0x00000036,0x0000,0x0000,{0xc0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};
    static const WCHAR cls[] = L"Windows.Networking.Connectivity.NetworkInformation";
    HSTRING key = NULL;
    NetInfo *net = NULL;
    Profile *profile = NULL;
    Profile3 *p3 = NULL;
    UsageOp *op = NULL;
    IAsyncInfo *info = NULL;
    UsageList *list = NULL;
    UINT32 n = 0;
    struct __x_ABI_CWindows_CNetworking_CConnectivity_CNetworkUsageStates states = {0};
    struct __x_ABI_CWindows_CFoundation_CDateTime end, begin;
    FILETIME now;
    GetSystemTimeAsFileTime(&now);
    memcpy(&end.UniversalTime, &now, 8);
    begin.UniversalTime = end.UniversalTime - 864000000000LL;
    if (FAILED(WindowsCreateString(cls, ARRAYSIZE(cls)-1, &key)) ||
        FAILED(RoGetActivationFactory(key, &net_id, (void **)&net)) ||
        FAILED(net->lpVtbl->GetInternetConnectionProfile(net, &profile)) || !profile ||
        FAILED(profile->lpVtbl->QueryInterface(profile, &profile_id, (void **)&p3)) ||
        FAILED(p3->lpVtbl->GetAttributedNetworkUsageAsync(p3, begin, end, states, &op)) ||
        FAILED(op->lpVtbl->QueryInterface(op, &async_id, (void **)&info))) goto done;
    for (int i = 0; ; ++i) {
        AsyncStatus status;
        if (FAILED(info->lpVtbl->get_Status(info, &status))) goto done;
        if (status == Completed) break;
        if (status != Started) goto done;
        if (i == 100) { info->lpVtbl->Cancel(info); goto done; }
        Sleep(50);
    }
    if (FAILED(op->lpVtbl->GetResults(op, &list)) || !list ||
        FAILED(list->lpVtbl->get_Size(list, &n))) goto done;
    if (n > capacity) {
        App *next = realloc(rows, (size_t)n * sizeof(App));
        if (!next) goto done;
        capacity = n;
        rows = next;
    }
    incomplete = 0;
    for (UINT32 i = 0; i < n; ++i) {
        Usage *u = NULL;
        HSTRING id = NULL;
        App a = {0};
        if (FAILED(list->lpVtbl->GetAt(list, i, &u)) || !u ||
            FAILED(u->lpVtbl->get_BytesReceived(u, &a.rx)) ||
            FAILED(u->lpVtbl->get_BytesSent(u, &a.tx))) {
            incomplete = 1;
        } else {
            if (FAILED(u->lpVtbl->get_AttributionName(u, &id)) || !WindowsGetStringLen(id)) {
                WindowsDeleteString(id);
                id = NULL;
                u->lpVtbl->get_AttributionId(u, &id);
            }
            const WCHAR *raw = WindowsGetStringRawBuffer(id, NULL);
            const WCHAR *slash = wcsrchr(raw, L'\\');
            const WCHAR *name = slash ? slash+1 : raw;
            int len = lstrlenW(name);
            if (len > 22) len = IS_HIGH_SURROGATE(name[21]) ? 21 : 22;
            a.len = WideCharToMultiByte(CP_UTF8, 0, name, len, (char *)a.name, sizeof a.name-1, NULL, NULL);
            rows[count++] = a;
        }
        WindowsDeleteString(id);
        DROP(u);
    }
    if (count) qsort(rows, count, sizeof(App), by_bytes);
done:
    DROP(list);
    if (info) info->lpVtbl->Close(info);
    DROP(info); DROP(op); DROP(p3); DROP(profile); DROP(net);
    WindowsDeleteString(key);
    RoUninitialize();
    return 0;
}

void np_apps_free(void) {
    if (!task) { free(rows); rows = NULL; count = capacity = 0; }
}
uint32_t np_apps_start(uint32_t usage) {
    if (task) return 0;
    if (capacity > 256 && count < capacity / 4) {
        free(rows);
        rows = NULL;
        count = capacity = 0;
    }
    sort_column = usage >> 1;
    task = CreateThread(NULL, 0, (usage & 1) ? traffic : snapshot, NULL, 0, NULL);
    return task != NULL;
}
uint32_t np_apps_poll(void) {
    if (!task) return 2;
    if (WaitForSingleObject(task, 0) != WAIT_OBJECT_0) return 0;
    CloseHandle(task);
    task = NULL;
    return incomplete ? 2 : 1;
}
uint32_t np_apps_read(uint32_t index, App *out) {
    if (task) return 0;
    if (index < count) *out = rows[index];
    return count;
}

