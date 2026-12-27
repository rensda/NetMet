// Starts NetMetSensors.exe, which lies next to it, with the same arguments and full rights. The runtime of a .NET program
// loads libraries that the environment names, and every program of the user can write there. So this small program gets
// the rights first, and passes on only the environment of the computer, which administrators set.
#include <windows.h>
#include <shlwapi.h>
#include <userenv.h>
#include <wchar.h>

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR arguments, int show) {
    (void)instance, (void)previous, (void)show;
    WCHAR program[MAX_PATH], command[MAX_PATH + 100];
    DWORD length = GetModuleFileNameW(NULL, program, MAX_PATH);
    if (!length || length == MAX_PATH || !PathRemoveFileSpecW(program) || !PathAppendW(program, L"NetMetSensors.exe")) return 1;
    if (swprintf(command, ARRAYSIZE(command), L"\"%ls\" %ls", program, arguments) < 0) return 1;

    void *environment;
    if (!CreateEnvironmentBlock(&environment, NULL, FALSE)) return 1;
    STARTUPINFOW startup = {.cb = sizeof startup};
    PROCESS_INFORMATION process;
    if (!CreateProcessW(program, command, NULL, NULL, FALSE, CREATE_UNICODE_ENVIRONMENT, environment, NULL, &startup, &process)) return 1;
    DWORD result = 1;
    WaitForSingleObject(process.hProcess, INFINITE);
    GetExitCodeProcess(process.hProcess, &result);
    return (int)result;
}
