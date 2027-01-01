// Runs inside NetMet.msi, as the user who installs or removes NetMet.
//   helper stop      closes a running NetMet
//   helper cleanup <UILevel>   removes what NetMet itself wrote to the registry, its history, and the service for the temperature of CPU, mainboard and memory
#include <windows.h>
#include <shellapi.h>
#include <shlwapi.h>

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

// The service belongs to the whole computer, so Windows asks for admin rights, and the service asks whether others still
// need it or its driver. If the user says no, it stays and is still listed among the installed apps.
static void remove_service(BOOL silent) {
    WCHAR program[MAX_PATH] = L"";
    DWORD size = sizeof program;
    if (RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\NetMetSensors", L"DisplayIcon",
                     RRF_RT_REG_SZ, NULL, program, &size) != ERROR_SUCCESS) return;
    SHELLEXECUTEINFOW info = {
        .cbSize = sizeof info, .fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_FLAG_NO_UI, .lpVerb = L"runas", .lpFile = program, .lpParameters = silent ? L"uninstall silent" : L"uninstall", .nShow = SW_SHOWNORMAL,
    };
    if (!ShellExecuteExW(&info) || !info.hProcess) return;
    WaitForSingleObject(info.hProcess, 120000);
    CloseHandle(info.hProcess);
}

// Only the files that NetMet has written, see archive.rs. The folders go if nothing else is in them.
static void remove_history(void) {
    WCHAR folder[MAX_PATH], path[MAX_PATH];
    DWORD length = ExpandEnvironmentStringsW(L"%LOCALAPPDATA%\\NetMet\\History", folder, MAX_PATH);
    if (!length || length > MAX_PATH || !PathCombineW(path, folder, L"history-*.tsv")) return;
    WIN32_FIND_DATAW file;
    HANDLE search = FindFirstFileW(path, &file);
    if (search != INVALID_HANDLE_VALUE) {
        do {
            if (PathCombineW(path, folder, file.cFileName)) DeleteFileW(path);
        } while (FindNextFileW(search, &file));
        FindClose(search);
    }
    if (RemoveDirectoryW(folder) && PathRemoveFileSpecW(folder)) RemoveDirectoryW(folder);
}

static void cleanup(BOOL silent) {
    remove_service(silent);
    remove_history();
    RegDeleteKeyValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run", L"NetMet");
    RegDeleteKeyValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run", L"NetMet");
    RegDeleteTreeW(HKEY_CURRENT_USER, L"Software\\NetMet");
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR arguments, int show) {
    (void)instance, (void)previous, (void)show;
    if (lstrcmpW(arguments, L"stop") == 0) stop();
    else if (lstrcmpW(arguments, L"cleanup 2") == 0) cleanup(TRUE); // msiexec /quiet
    else if (StrCmpNW(arguments, L"cleanup ", 8) == 0) cleanup(FALSE);
    else return 1;
    return 0;
}
