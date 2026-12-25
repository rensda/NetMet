// Runs inside NetMet.msi, as the user who installs or removes NetMet.
//   helper stop      closes a running NetMet
//   helper cleanup   removes what NetMet itself wrote to the registry
#include <windows.h>

static void stop(void) {
    for (int attempt = 0; attempt < 5; attempt++) {
        HWND window = FindWindowW(L"NetMetMain", NULL);
        if (!window) return;
        DWORD id = 0;
        GetWindowThreadProcessId(window, &id);
        HANDLE process = OpenProcess(SYNCHRONIZE | PROCESS_TERMINATE, FALSE, id);
        PostMessageW(window, WM_CLOSE, 0, 0);
        if (!process) {
            Sleep(1000);
            continue;
        }
        if (WaitForSingleObject(process, 10000) != WAIT_OBJECT_0) {
            TerminateProcess(process, 1);
            WaitForSingleObject(process, 5000);
        }
        CloseHandle(process);
    }
}

static void cleanup(void) {
    RegDeleteKeyValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run", L"NetMet");
    RegDeleteKeyValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run", L"NetMet");
    RegDeleteTreeW(HKEY_CURRENT_USER, L"Software\\NetMet");
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR arguments, int show) {
    (void)instance, (void)previous, (void)show;
    if (lstrcmpW(arguments, L"stop") == 0) stop();
    else if (lstrcmpW(arguments, L"cleanup") == 0) cleanup();
    else return 1;
    return 0;
}
