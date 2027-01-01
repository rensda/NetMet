using System.Globalization;
using Microsoft.Win32;

/// The language of the messages: the one chosen in NetMet, otherwise that of Windows.
static class Texts {
    static readonly bool IsGerman = Registry.GetValue(@"HKEY_CURRENT_USER\Software\NetMet", "language", null) switch {
        "german" => true,
        "english" => false,
        _ => CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "de",
    };

    public static string Pick(string german, string english) => IsGerman ? german : english;
}
