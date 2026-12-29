#define WIN32_LEAN_AND_MEAN
#define UNICODE
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <windns.h>
#include <stdint.h>

typedef struct { uint32_t type, hardware, up; } Adapter;
uint32_t np_adapter(uint32_t index, Adapter *out) {
    MIB_IF_ROW2 row = {0};
    row.InterfaceIndex = index;
    DWORD error = GetIfEntry2(&row);
    if (!error) {
        out->type = row.Type;
        out->hardware = row.InterfaceAndOperStatusFlags.HardwareInterface;
        out->up = row.OperStatus == IfOperStatusUp;
    }
    return error;
}

typedef struct { uint32_t error, ms; } Lookup;
static HANDLE lookup;
static Lookup last;

static DWORD WINAPI resolve_example(void *unused) {
    (void)unused;
    PDNS_RECORDW records = NULL;
    ULONGLONG start = GetTickCount64();
    DWORD error = DnsQuery_W(L"example.com.", DNS_TYPE_A,
        DNS_QUERY_BYPASS_CACHE | DNS_QUERY_NO_HOSTS_FILE | DNS_QUERY_NO_MULTICAST,
        NULL, &records, NULL);
    last.ms = (uint32_t)(GetTickCount64() - start);
    if (!error) {
        error = DNS_INFO_NO_RECORDS;
        for (PDNS_RECORDW r = records; r; r = r->pNext) {
            if (r->wType == DNS_TYPE_A && r->Flags.S.Section == DnsSectionAnswer) {
                error = 0;
                break;
            }
        }
    }
    if (records) DnsRecordListFree(records, DnsFreeRecordList);
    last.error = error;
    return 0;
}

uint32_t np_dns_begin(void) {
    if (lookup) return ERROR_BUSY;
    lookup = CreateThread(NULL, 0, resolve_example, NULL, 0, NULL);
    return lookup ? 0 : GetLastError();
}
uint32_t np_dns_result(Lookup *out) {
    if (!lookup) { out->error = ERROR_INVALID_HANDLE; return 1; }
    DWORD state = WaitForSingleObject(lookup, 0);
    if (state == WAIT_TIMEOUT) return 0;
    if (state == WAIT_OBJECT_0) *out = last;
    else out->error = GetLastError();
    CloseHandle(lookup);
    lookup = NULL;
    return 1;
}

#include <wlanapi.h>
#include <ras.h>
#include <raserror.h>
#include <stddef.h>

typedef struct { uint32_t wifi, quality, vpn, preferred; } Radio;
static Radio radio;
static HANDLE radio_thread;

// Only inspect connected interfaces. No scans, profile names or BSSIDs.
static void wifi_status(Radio *out) {
    HANDLE client = NULL;
    DWORD version = 0;
    WLAN_INTERFACE_INFO_LIST *list = NULL;
    out->wifi = 4;
    DWORD err = WlanOpenHandle(2, NULL, &version, &client);
    if (err) return;
    err = WlanEnumInterfaces(client, NULL, &list);
    if (!err && list) {
        out->wifi = list->dwNumberOfItems ? 1 : 2;
        WLAN_INTERFACE_INFO *chosen = NULL;
        for (DWORD i = 0; i < list->dwNumberOfItems; ++i) {
            WLAN_INTERFACE_INFO *item = &list->InterfaceInfo[i];
            if (item->isState != wlan_interface_state_connected) continue;
            NET_LUID luid;
            NET_IFINDEX index;
            if (!ConvertInterfaceGuidToLuid(&item->InterfaceGuid, &luid) &&
                !ConvertInterfaceLuidToIndex(&luid, &index) && index == out->preferred) {
                chosen = item;
                break;
            }
            if (!chosen) chosen = item;
        }
        if (chosen) {
            DWORD size = 0;
            void *data = NULL;
            out->wifi = 3;
            err = WlanQueryInterface(client, &chosen->InterfaceGuid,
                wlan_intf_opcode_realtime_connection_quality, NULL, &size, &data, NULL);
            if (!err && data && size >= offsetof(WLAN_REALTIME_CONNECTION_QUALITY, linksInfo)) {
                out->quality = ((WLAN_REALTIME_CONNECTION_QUALITY *)data)->ulLinkQuality;
                out->wifi = 5;
            } else if (err == ERROR_INVALID_PARAMETER || err == ERROR_NOT_SUPPORTED) {
                if (data) WlanFreeMemory(data);
                data = NULL;
                err = WlanQueryInterface(client, &chosen->InterfaceGuid,
                    wlan_intf_opcode_current_connection, NULL, &size, &data, NULL);
                if (!err && data && size >= sizeof(WLAN_CONNECTION_ATTRIBUTES)) {
                    WLAN_CONNECTION_ATTRIBUTES *attr = data;
                    out->quality = attr->wlanAssociationAttributes.wlanSignalQuality;
                    out->wifi = 5;
                }
            }
            if (data) WlanFreeMemory(data);
            if (out->quality > 100) out->wifi = 3;
        }
    }
    if (list) WlanFreeMemory(list);
    WlanCloseHandle(client, NULL);
}

static DWORD WINAPI radio_worker(void *unused) {
    (void)unused;
    RASCONNW first = {0};
    first.dwSize = sizeof first;
    DWORD bytes = sizeof first, count = 0;
    RASCONNW *items = &first;
    DWORD err = RasEnumConnectionsW(items, &bytes, &count);
    if (err == ERROR_BUFFER_TOO_SMALL && bytes >= sizeof first) {
        items = HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, bytes);
        if (items) {
            items->dwSize = sizeof first;
            err = RasEnumConnectionsW(items, &bytes, &count);
        }
    }
    if (!err) {
        for (DWORD i = 0; i < count; ++i) {
            if (lstrcmpiW(items[i].szDeviceType, L"vpn") != 0) continue;
            RASCONNSTATUSW status = {0};
            status.dwSize = sizeof status;
            if (!RasGetConnectStatusW(items[i].hrasconn, &status) &&
                status.rasconnstate == RASCS_Connected) radio.vpn = 1;
        }
    }
    if (items && items != &first) HeapFree(GetProcessHeap(), 0, items);
    wifi_status(&radio);
    return 0;
}

uint32_t np_radio_begin(uint32_t preferred) {
    if (radio_thread) return ERROR_BUSY;
    ZeroMemory(&radio, sizeof radio);
    radio.preferred = preferred;
    radio_thread = CreateThread(NULL, 0, radio_worker, NULL, 0, NULL);
    return radio_thread ? 0 : GetLastError();
}
uint32_t np_radio_poll(Radio *out) {
    if (!radio_thread) { out->wifi = 4; return 1; }
    DWORD state = WaitForSingleObject(radio_thread, 0);
    if (state == WAIT_TIMEOUT) return 0;
    if (state == WAIT_OBJECT_0) *out = radio;
    else out->wifi = 4;
    CloseHandle(radio_thread);
    radio_thread = NULL;
    return 1;
}



// Resolve only the named game selected by the user. No background enumeration.
static HANDLE game_task;
static DWORD game_ip;
static DWORD WINAPI game_worker(void *arg) {
    PDNS_RECORDW records=NULL;
    game_ip=0;
    if(!DnsQuery_W((LPCWSTR)arg,DNS_TYPE_A,DNS_QUERY_NO_MULTICAST,NULL,&records,NULL)){
        for(PDNS_RECORDW r=records;r;r=r->pNext){
            if(r->wType==DNS_TYPE_A && r->Flags.S.Section==DnsSectionAnswer){
                DWORD ip=r->Data.A.IpAddress;
                if((ip&255)>0 && (ip&255)<224 && (ip>>24)!=255) { game_ip=ip; break; }
            }
        }
    }
    if(records) DnsRecordListFree(records,DnsFreeRecordList);
    return 0;
}
int np_game_begin(uint32_t id) {
    static const WCHAR *const endpoints[]={
        L"login.p1.worldoftanks.eu.",
        L"login0.wotblitz.eu.",
        L"login1.worldofwarships.eu.",
        L"login-eu.worldofwarplanes.com.",
        L"world1.runescape.com.",
        L"oldschool1.runescape.com.",
        L"api.steampowered.com.",
        L"api.steampowered.com.",
        L"api.steampowered.com.",
        L"auth.riotgames.com.",
        L"auth.riotgames.com.",
        L"auth.riotgames.com.",
        L"eu.actual.battle.net.",
        L"eu.actual.battle.net.",
        L"eu.actual.battle.net.",
        L"eu.actual.battle.net.",
        L"api.guildwars2.com.",
        L"login.eveonline.com.",
        L"api.warframe.com.",
        L"auth.roblox.com.",
        L"www.bungie.net.",
        L"api.pubg.com.",
        L"api.clashroyale.com.",
        L"api.brawlstars.com.",
    };
    if(game_task || id<1 || (id>3 && (id<7 || id-7>=ARRAYSIZE(endpoints)))) return 0;
    const WCHAR *host=id>=7?endpoints[id-7]:id==1?L"ping-de.ds.on.epicgames.com.":
        id==2?L"ping-va.ds.on.epicgames.com.":L"mc.hypixel.net.";
    game_task=CreateThread(NULL,0,game_worker,(void*)host,0,NULL);
    return game_task!=NULL;
}
uint32_t np_game_poll(void) {
    if(!game_task) return 0;
    if(WaitForSingleObject(game_task,0)==WAIT_TIMEOUT) return UINT32_MAX;
    CloseHandle(game_task);
    game_task=NULL;
    return game_ip;
}
