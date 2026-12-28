// Starts NetMetSensors.exe, which lies next to it, with the same arguments and full rights. The runtime of a .NET program
// loads libraries that the environment names, and every program of the user can write there. So this small program gets
// the rights first, and passes on only the environment of the computer, which administrators set. The runtime also looks for
// these names in the registry of the user, but not for one that the environment holds.
#include <windows.h>
#include <shlwapi.h>
#include <userenv.h>
#include <wchar.h>

// The environment of the computer, in order, with profiling switched off.
static WCHAR *environment_without_profiler(void) {
    static const WCHAR name[] = L"COR_ENABLE_PROFILING=", off[] = L"COR_ENABLE_PROFILING=0";
    void *block;
    if (!CreateEnvironmentBlock(&block, NULL, FALSE)) return NULL;
    size_t length = 1;
    for (const WCHAR *entry = block; *entry; entry += wcslen(entry) + 1) length += wcslen(entry) + 1;
    WCHAR *result = HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, (length + ARRAYSIZE(off)) * sizeof(WCHAR));
    if (!result) return NULL;
    WCHAR *end = result;
    BOOL written = FALSE;
    for (const WCHAR *entry = block; *entry; entry += wcslen(entry) + 1) {
        if (!_wcsnicmp(entry, name, ARRAYSIZE(name) - 1)) continue;
        if (!written && _wcsicmp(entry, name) > 0) {
            end = wcscpy(end, off) + ARRAYSIZE(off);
            written = TRUE;
        }
        end = wcscpy(end, entry) + wcslen(entry) + 1;
    }
    if (!written) wcscpy(end, off);
    return result;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR arguments, int show) {
    (void)instance, (void)previous, (void)show;
    WCHAR program[MAX_PATH], command[MAX_PATH + 100];
    DWORD length = GetModuleFileNameW(NULL, program, MAX_PATH);
    if (!length || length == MAX_PATH || !PathRemoveFileSpecW(program) || !PathAppendW(program, L"NetMetSensors.exe")) return 1;
    if (swprintf(command, ARRAYSIZE(command), L"\"%ls\" %ls", program, arguments) < 0) return 1;

    WCHAR *environment = environment_without_profiler();
    if (!environment) return 1;
    STARTUPINFOW startup = {.cb = sizeof startup};
    PROCESS_INFORMATION process;
    if (!CreateProcessW(program, command, NULL, NULL, FALSE, CREATE_UNICODE_ENVIRONMENT, environment, NULL, &startup, &process)) return 1;
    DWORD result = 1;
    WaitForSingleObject(process.hProcess, INFINITE);
    GetExitCodeProcess(process.hProcess, &result);
    return (int)result;
}
