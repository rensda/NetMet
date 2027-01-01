// Measures the temperature of CPU, mainboard and memory and the speed of fans for NetMet. Windows only hands them to a driver, and only an
// administrator may ask that driver, so this runs as a service apart from NetMet itself. The program next to NetMet only
// sets up: it contains the one that gets installed, see NetMetSensors.csproj.
//   NetMetSensors install [silent]              sets up the driver and the service, or replaces an older service
//   NetMetSensors uninstall                     removes the service and asks whether to remove the driver too
//   NetMetSensors uninstall silent [driver]     asks nothing and removes the driver only with "driver"
//   NetMetSensors service                       started by Windows
using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.ServiceProcess;
using System.Windows.Forms;

static class Program {
    const string Title = "NetMet Sensoren";

    static int Main(string[] arguments) {
        AppDomain.CurrentDomain.AssemblyResolve += Load;
        var silent = arguments.Length > 1 && arguments[1] == "silent";
        try {
            switch (arguments.Length > 0 ? arguments[0] : "") {
                case "service":
                    ServiceBase.Run(new SensorService());
                    return 0;
                case "install":
                    Tell(Setup.Install(), silent);
                    return 0;
                case "uninstall":
                    if (!silent && Ask(Texts.Pick("Den Dienst „NetMet Sensoren“ entfernen? NetMet zeigt dann für alle Benutzer dieses PCs keine Temperatur von CPU, Mainboard und RAM und keine Drehzahl der daran angeschlossenen Lüfter mehr an.",
                        "Remove the service “NetMet Sensoren”? NetMet will then no longer show the temperature of CPU, mainboard and RAM or the speed of the fans connected to the mainboard, for all users of this PC.")) != DialogResult.Yes) return 0;
                    var driver = Setup.InstalledDriver && (silent ? arguments.Contains("driver") : Ask(Texts.Pick("Auch den Treiber PawnIO entfernen, den NetMet eingerichtet hat? Andere Messprogramme wie LibreHardwareMonitor brauchen ihn vielleicht.",
                        "Also remove the driver PawnIO, which NetMet has set up? Other monitoring programs such as LibreHardwareMonitor may need it.")) == DialogResult.Yes);
                    Tell(Setup.Uninstall(driver), silent);
                    return 0;
                default:
                    return 2;
            }
        } catch (Exception error) {
            if (silent) Console.Error.WriteLine(error);
            else Show(Texts.Pick($"Das hat nicht geklappt:\n\n{error.Message}",
                $"That did not work:\n\n{error.Message}"), MessageBoxIcon.Error);
            return 1;
        }
    }

    static void Tell(string? text, bool silent) {
        if (text == null) return;
        if (silent) Console.WriteLine(text);
        else Show(text, MessageBoxIcon.Information);
    }

    static void Show(string text, MessageBoxIcon icon) =>
        MessageBox.Show(text, Title, MessageBoxButtons.OK, icon);

    static DialogResult Ask(string text) =>
        MessageBox.Show(text, Title, MessageBoxButtons.YesNo, MessageBoxIcon.Question);

    // The libraries are resources of this program.
    static Assembly? Load(object sender, ResolveEventArgs request) {
        using var stream = Resource(new AssemblyName(request.Name).Name + ".dll");
        if (stream == null) return null;
        var content = new MemoryStream();
        stream.CopyTo(content);
        return Assembly.Load(content.ToArray());
    }

    public static Stream? Resource(string name) => Assembly.GetExecutingAssembly().GetManifestResourceStream(name);
}
