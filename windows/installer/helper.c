// Runs inside NetMet.msi, as the user who installs or removes NetMet.
//   helper stop      closes a running NetMet
//   helper cleanup   removes what NetMet itself wrote to the registry, and the service for CPU and mainboard temperature
#include <windows.h>
#include <shellapi.h>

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

// The service belongs to the whole computer, so Windows asks for admin rights. If the user says no, it stays and is
// still listed among the installed apps.
static void remove_service(void) {
    WCHAR program[MAX_PATH] = L"";
    DWORD size = sizeof program;
    if (RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\NetMetSensors", L"DisplayIcon",
                     RRF_RT_REG_SZ, NULL, program, &size) != ERROR_SUCCESS) return;
    SHELLEXECUTEINFOW info = {
        .cbSize = sizeof info, .fMask = SEE_MASK_NOCLOSEPROCESS, .lpVerb = L"runas", .lpFile = program, .lpParameters = L"uninstall silent", .nShow = SW_SHOWNORMAL,
    };
    if (!ShellExecuteExW(&info) || !info.hProcess) return;
    WaitForSingleObject(info.hProcess, 120000);
    CloseHandle(info.hProcess);
}

static void cleanup(void) {
    remove_service();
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
