// Glyphix Setup: установщик Glyphix для Windows 10/11 (.NET Framework 4.8, WinForms, один exe, без внешних зависимостей).
// Интерфейс, ярлыки (COM), реестр, остановка запущенного Glyphix, удаление. Вся «чистая» логика - в SetupCore.cs.
// PowerShell exe НЕ запускает при установке. Единственное исключение - удаление (/uninstall): откат иконок силами самого
// приложения: powershell.exe -File "<папка>\app\Glyphix.ps1" -Cli -Undo (наш файл, только при удалении).
// Адрес источника зашит (Installer.DefaultBaseUrl) и не переопределяется ни аргументами, ни переменными окружения.
// Режим /update /wait-pid <PID> [/S]: обновление БЕЗ мастера - компактное окно (или без окна при /S): ждёт выхода приложения, скачивает и
// проверяет файлы, подменяет app\, обновляет ярлыки и запись об удалении, запускает Glyphix. Его запускает само приложение (кнопка «Обновить»).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.IO;
using System.Management;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.8", FrameworkDisplayName = ".NET Framework 4.8")]
[assembly: AssemblyTitle("Glyphix Setup")]
[assembly: AssemblyProduct("Glyphix")]
[assembly: AssemblyCompany("F1KS")]
[assembly: AssemblyDescription("Установщик Glyphix")]
[assembly: AssemblyCopyright("© 2026 F1KS")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]
[assembly: System.Runtime.InteropServices.ComVisible(false)]

namespace Glyphix.Setup
{
    // ================================================================ журнал
    internal static class Log
    {
        static readonly object Gate = new object();
        public static readonly string FilePath = Path.Combine(Path.GetTempPath(), "GlyphixSetup.log");

        public static void Start()
        {
            try
            {
                if (File.Exists(FilePath) && new FileInfo(FilePath).Length > 512 * 1024) File.Delete(FilePath);
            }
            catch { }
            Write("==== Glyphix Setup " + Application.ProductVersion + ", " + Environment.OSVersion.VersionString + ", 64bit=" + Environment.Is64BitProcess + " ====");
        }

        public static void Write(string s)
        {
            try
            {
                lock (Gate)
                    File.AppendAllText(FilePath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  " + s + Environment.NewLine, Encoding.UTF8);
            }
            catch { }
        }
    }

    // ================================================================ COM: ярлык + AppUserModelID (как Install-AppShortcuts / SI_AumidCode в Engine.ps1)
    [ComImport, Guid("00021401-0000-0000-C000-000000000046")]
    internal class CShellLinkObject { }

    [ComImport, Guid("000214F9-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellLinkW
    {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszFile, int cch, IntPtr pfd, uint fFlags);
        void GetIDList(out IntPtr ppidl);
        void SetIDList(IntPtr pidl);
        void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszName, int cch);
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszDir, int cch);
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);
        void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszArgs, int cch);
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);
        void GetHotkey(out short pwHotkey);
        void SetHotkey(short wHotkey);
        void GetShowCmd(out int piShowCmd);
        void SetShowCmd(int iShowCmd);
        void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszIconPath, int cch, out int piIcon);
        void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string pszIconPath, int iIcon);
        void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string pszPathRel, uint dwReserved);
        void Resolve(IntPtr hwnd, uint fFlags);
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string pszFile);
    }

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    internal struct PropertyKey
    {
        public Guid fmtid;
        public uint pid;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct PropVariant
    {
        public ushort vt;
        public ushort r1;
        public ushort r2;
        public ushort r3;
        public IntPtr p;
        public int p2;
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IPropertyStore
    {
        void GetCount(out uint cProps);
        void GetAt(uint iProp, out PropertyKey pkey);
        void GetValue(ref PropertyKey key, out PropVariant pv);
        void SetValue(ref PropertyKey key, ref PropVariant pv);
        void Commit();
    }

    internal static class ShortcutWriter
    {
        public const string AppId = "F1KS.Glyphix";

        [DllImport("ole32.dll")]
        static extern int PropVariantClear(ref PropVariant pvar);

        // PKEY_AppUserModel_ID = {9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3}, 5
        static PropertyKey AppIdKey()
        {
            PropertyKey k = new PropertyKey();
            k.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
            k.pid = 5;
            return k;
        }

        // wscript.exe "<launch.vbs>", рабочая папка - НЕ app\ (процесс не должен держать папку приложения), иконка app.ico, AUMID F1KS.Glyphix
        public static void Create(string lnkPath, string target, string arguments, string workDir, string icon, string description)
        {
            string dir = Path.GetDirectoryName(lnkPath);
            if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
            object link = new CShellLinkObject();
            try
            {
                IShellLinkW sl = (IShellLinkW)link;
                sl.SetPath(target);
                sl.SetArguments(arguments);
                sl.SetWorkingDirectory(workDir);
                sl.SetIconLocation(icon, 0);
                sl.SetDescription(description);
                IPropertyStore store = (IPropertyStore)link;
                PropertyKey key = AppIdKey();
                // VT_LPWSTR вручную: InitPropVariantFromString - inline-функция из propvarutil.h, в propsys.dll её НЕТ
                // (DllImport дал бы EntryPointNotFoundException и ни одного ярлыка). Строку освобождает PropVariantClear (CoTaskMemFree).
                PropVariant pv = new PropVariant();
                pv.vt = 31;      // VT_LPWSTR
                pv.p = Marshal.StringToCoTaskMemUni(AppId);
                try
                {
                    store.SetValue(ref key, ref pv);
                    store.Commit();
                }
                finally { PropVariantClear(ref pv); }
                ((IPersistFile)link).Save(lnkPath, true);
            }
            finally { Marshal.FinalReleaseComObject(link); }
        }
    }

    // ================================================================ Windows-часть установки
    internal static class Platform
    {
        public static string Home
        {
            get
            {
                string la = Environment.GetEnvironmentVariable("LOCALAPPDATA");
                if (string.IsNullOrEmpty(la)) la = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if (!IsFullyQualified(la)) la = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if (!IsFullyQualified(la)) throw new SetupException("Не удалось определить папку %LOCALAPPDATA%.");
                return Path.Combine(la, "Glyphix");
            }
        }

        // "C:\..." или UNC; не "C:x", не "\\x", не относительный, без %..% и кавычек
        static bool IsFullyQualified(string p)
        {
            if (string.IsNullOrEmpty(p) || p.IndexOf('%') >= 0 || p.IndexOf('"') >= 0 || p.IndexOfAny(Path.GetInvalidPathChars()) >= 0) return false;
            if (p.Length >= 3 && char.IsLetter(p[0]) && p[1] == ':' && (p[2] == '\\' || p[2] == '/')) return true;
            return p.StartsWith(@"\\", StringComparison.Ordinal) && p.Length > 2 && p[2] != '?' && p[2] != '.';
        }

        public static string SelfPath { get { return Application.ExecutablePath; } }

        // копия без альтернативных потоков (File.Copy перенёс бы Zone.Identifier «из интернета» -> предупреждение при запуске из «Приложений»)
        public static void CopyFileData(string from, string to)
        {
            using (FileStream i = new FileStream(from, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (FileStream o = new FileStream(to, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                i.CopyTo(o);
        }

        public const string TempUninstallPrefix = "GlyphixUninstall_";

        // Удаление запускается из %LOCALAPPDATA%\Glyphix\GlyphixSetup.exe: себя из папки не удалить. Как у NSIS - копия в %TEMP%
        // запускается с /uninstall /fromtemp и удаляет папку целиком (без cmd/ping/del). true - копия запущена, этому процессу выйти.
        public static bool RelaunchFromTemp()
        {
            string home = Home;
            string self = Path.GetFullPath(SelfPath);
            if (!FsUtil.IsInside(self, home)) return false;
            string tmp = Path.Combine(Path.GetTempPath(), TempUninstallPrefix + Guid.NewGuid().ToString("N").Substring(0, 8) + ".exe");
            try
            {
                CopyFileData(self, tmp);
                ProcessStartInfo psi = new ProcessStartInfo(tmp, "/uninstall /fromtemp");
                psi.UseShellExecute = false;
                psi.WorkingDirectory = Path.GetTempPath();
                Process.Start(psi).Dispose();
                Log.Write("uninstall relaunched from " + tmp);
                return true;
            }
            catch (Exception ex)
            {
                Log.Write("relaunch from temp failed: " + ex.Message);      // например, политика запрещает exe из %TEMP% - удаляем отсюда, exe останется
                try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
                return false;
            }
        }

        // старые копии удаления в %TEMP% (свою - нет); только наши имена, только файлы, не ссылки
        public static void CleanTempCopies()
        {
            try
            {
                string self = Path.GetFullPath(SelfPath);
                DateTime limit = DateTime.UtcNow.AddHours(-1);
                foreach (string f in Directory.GetFiles(Path.GetTempPath(), TempUninstallPrefix + "*.exe"))
                {
                    try
                    {
                        if (string.Equals(Path.GetFullPath(f), self, StringComparison.OrdinalIgnoreCase) || FsUtil.IsReparsePoint(f)) continue;
                        if (File.GetLastWriteTimeUtc(f) < limit) File.Delete(f);
                    }
                    catch { }
                }
            }
            catch { }
        }
        public static string InstalledSetupPath(string home) { return Path.Combine(home, "GlyphixSetup.exe"); }
        const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\Glyphix";

        public static string[] ShortcutPaths()
        {
            return new string[] {
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Glyphix.lnk"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Desktop), "Glyphix.lnk")
            };
        }

        // ---- запущенный Glyphix
        public static RunningAppOps RunningOps()
        {
            RunningAppOps o = new RunningAppOps();
            o.GetPids = GetGlyphixPids;
            o.MutexHeld = MutexHeld;
            o.Close = delegate (IList<int> pids)
            {
                foreach (int pid in pids)
                {
                    try { using (Process p = Process.GetProcessById(pid)) p.CloseMainWindow(); } catch { }
                }
            };
            o.Kill = delegate (int pid)
            {
                using (Process p = Process.GetProcessById(pid)) p.Kill();
            };
            return o;
        }

        static IList<int> GetGlyphixPids()
        {
            List<int> res = new List<int>();
            int self = Process.GetCurrentProcess().Id;
            try
            {
                using (ManagementObjectSearcher s = new ManagementObjectSearcher("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='powershell.exe' OR Name='pwsh.exe'"))
                using (ManagementObjectCollection c = s.Get())
                {
                    foreach (ManagementBaseObject o in c)
                    {
                        using (o)
                        {
                            int pid = Convert.ToInt32(o["ProcessId"]);
                            string cl = o["CommandLine"] as string;
                            if (pid != self && RunningApp.IsGlyphixCommandLine(cl)) res.Add(pid);
                        }
                    }
                }
            }
            catch (Exception ex) { Log.Write("WMI: " + ex.Message); }
            return res;
        }

        // мьютекс единственного экземпляра окна приложения: Local\Glyphix.App
        static bool MutexHeld()
        {
            Mutex m = null;
            try { return Mutex.TryOpenExisting("Local\\Glyphix.App", out m); }
            catch (UnauthorizedAccessException) { return true; }      // существует, но открыть нельзя
            catch { return false; }
            finally { if (m != null) m.Dispose(); }
        }

        // жив ли процесс, запустивший обновление (дескриптор держим: pid не подменится новым процессом)
        public static Func<bool> PidAlive(int pid)
        {
            Process p;
            try { p = Process.GetProcessById(pid); }
            catch { return delegate () { return false; }; }
            return delegate ()
            {
                try { p.Refresh(); return !p.HasExited; }
                catch { return false; }
            };
        }

        public static string WScript { get { return Path.Combine(Environment.SystemDirectory, "wscript.exe"); } }

        // ---- ярлыки
        public static void CreateShortcuts(string home) { CreateShortcuts(home, ShortcutPaths()); }

        public static void CreateShortcuts(string home, IList<string> paths)
        {
            string vbs = Path.Combine(Path.Combine(home, "app"), "launch.vbs");
            string ico = Path.Combine(Path.Combine(Path.Combine(home, "app"), "assets"), "app.ico");
            foreach (string p in paths)
            {
                ShortcutWriter.Create(p, WScript, "\"" + vbs + "\"", home, ico, "Glyphix");
                Log.Write("shortcut: " + p);
            }
        }

        // ---- копия установщика (для «Приложения и возможности») + запись об удалении
        public static void CopySelf(string home)
        {
            string self = SelfPath;
            string dest = InstalledSetupPath(home);
            if (string.Equals(Path.GetFullPath(self), Path.GetFullPath(dest), StringComparison.OrdinalIgnoreCase)) return;
            string tmp = dest + "." + Guid.NewGuid().ToString("N").Substring(0, 8) + ".tmp";
            try
            {
                CopyFileData(self, tmp);
                if (File.Exists(dest)) File.Replace(tmp, dest, null); else File.Move(tmp, dest);
            }
            finally { try { if (File.Exists(tmp)) File.Delete(tmp); } catch { } }
            Log.Write("setup copy: " + dest);
        }

        public static void RegisterUninstall(string home, string version)
        {
            string app = Path.Combine(home, "app");
            long size = 0;
            foreach (string rel in FsUtil.RelFiles(app))
            {
                try { size += new FileInfo(FsUtil.Combine(app, rel)).Length; } catch { }
            }
            using (RegistryKey k = Registry.CurrentUser.CreateSubKey(UninstallKey))
            {
                k.SetValue("DisplayName", "Glyphix");
                k.SetValue("DisplayVersion", version);
                k.SetValue("Publisher", "F1KS");
                k.SetValue("DisplayIcon", Path.Combine(Path.Combine(app, "assets"), "app.ico"));
                k.SetValue("InstallLocation", home);
                k.SetValue("InstallDate", DateTime.Now.ToString("yyyyMMdd"));
                k.SetValue("URLInfoAbout", "https://github.com/F1KS-FK/glyphix");
                k.SetValue("UninstallString", "\"" + InstalledSetupPath(home) + "\" /uninstall");
                k.SetValue("NoModify", 1, RegistryValueKind.DWord);
                k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                k.SetValue("EstimatedSize", (int)Math.Min(int.MaxValue, size / 1024), RegistryValueKind.DWord);
            }
            Log.Write("uninstall key written");
        }

        public static void UnregisterUninstall()
        {
            Registry.CurrentUser.DeleteSubKeyTree(UninstallKey, false);
        }

        // ---- запуск приложения: wscript.exe launch.vbs, рабочая папка - не app\
        public static void LaunchApp(string home)
        {
            string vbs = Path.Combine(Path.Combine(home, "app"), "launch.vbs");
            ProcessStartInfo psi = new ProcessStartInfo(WScript, "\"" + vbs + "\"");
            psi.UseShellExecute = false;
            psi.WorkingDirectory = home;
            Process.Start(psi).Dispose();
        }

        // ---- удаление: откат иконок силами самого приложения (единственный запуск PowerShell, только наш файл)
        // возвращает код выхода; -1: не запустился / не уложился во время
        public static int RunUndo(string home, out string output)
        {
            output = "";
            string script = Path.Combine(Path.Combine(home, "app"), "Glyphix.ps1");
            string appDir = Path.Combine(home, "app");
            if (!File.Exists(script) || FsUtil.IsReparsePoint(appDir) || FsUtil.IsReparsePoint(script))
            {
                output = "Glyphix.ps1 не найден";
                return -1;
            }
            string ps = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            ProcessStartInfo psi = new ProcessStartInfo(ps, "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\" -Cli -Undo");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = home;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.StandardOutputEncoding = Encoding.UTF8;
            psi.StandardErrorEncoding = Encoding.UTF8;
            StringBuilder sb = new StringBuilder();
            using (Process p = new Process())
            {
                p.StartInfo = psi;
                p.OutputDataReceived += delegate (object s, DataReceivedEventArgs e) { if (e.Data != null) lock (sb) sb.AppendLine(e.Data); };
                p.ErrorDataReceived += delegate (object s, DataReceivedEventArgs e) { if (e.Data != null) lock (sb) sb.AppendLine(e.Data); };
                p.Start();
                p.BeginOutputReadLine();
                p.BeginErrorReadLine();
                if (!p.WaitForExit(10 * 60 * 1000))
                {
                    try { p.Kill(); } catch { }
                    lock (sb) output = sb.ToString();
                    return -1;
                }
                p.WaitForExit();
                lock (sb) output = sb.ToString();
                return p.ExitCode;
            }
        }

        // Удалить ярлыки, запись в реестре и папку данных (без перехода по ссылкам). keepData (откат иконок не удался): удаляются
        // только app\ и копия установщика - backup\, packs\, applied\, start11\ и т.п. остаются: на эти .ico/.png ещё ссылаются
        // невозвращённые ярлыки и плитки, а бэкап нужен, чтобы откатить их после переустановки. Возвращает список замечаний.
        public static List<string> RemoveAll(string home, bool keepData)
        {
            List<string> notes = new List<string>();
            foreach (string p in ShortcutPaths())
            {
                try { if (File.Exists(p)) { File.Delete(p); Log.Write("removed " + p); } }
                catch (Exception ex) { notes.Add("Ярлык не удалён: " + p); Log.Write("shortcut: " + ex.Message); }
            }
            try { UnregisterUninstall(); }
            catch (Exception ex) { notes.Add("Запись в «Приложениях и возможностях» не удалена."); Log.Write("registry: " + ex.Message); }

            string self = Path.GetFullPath(SelfPath);
            bool selfInside = Directory.Exists(home) && FsUtil.IsInside(self, home);      // запасной путь: копия в %TEMP% не запустилась
            Func<string, bool> keep = delegate (string path)
            {
                return selfInside && string.Equals(Path.GetFullPath(path), self, StringComparison.OrdinalIgnoreCase);
            };
            if (Directory.Exists(home))
            {
                if (FsUtil.IsReparsePoint(home))
                {
                    notes.Add("Папка «" + home + "» — ссылка, её содержимое не тронуто.");
                }
                else if (keepData)
                {
                    string app = Path.Combine(home, "app");
                    if (!FsUtil.SafeDeleteTree(app, null)) notes.Add("Часть файлов в «" + app + "» не удалилась (заняты?). Удали папку вручную.");
                    string setupCopy = InstalledSetupPath(home);
                    try { if (!keep(setupCopy) && File.Exists(setupCopy) && !FsUtil.IsReparsePoint(setupCopy)) File.Delete(setupCopy); } catch { }
                    notes.Add("Данные Glyphix (копии прежних иконок и т.п.) оставлены в «" + home + "»: установи Glyphix снова и нажми «Откатить всё», затем удали.");
                }
                else
                {
                    bool all = FsUtil.SafeDeleteTree(home, keep);
                    if (!all && !selfInside) notes.Add("Часть файлов в «" + home + "» не удалилась (заняты?). Удали папку вручную.");
                }
            }
            if (selfInside && File.Exists(self))
                notes.Add("Файл «" + self + "» удали вручную после закрытия окна.");
            return notes;
        }
    }

    // ================================================================ окно
    internal enum Mode { Install, Uninstall }
    internal enum View { Welcome, Working, Done, Error }

    internal sealed class SetupForm : Form
    {
        // палитра приложения
        static readonly Color Bg = Color.FromArgb(0x0B, 0x10, 0x20);
        static readonly Color Card = Color.FromArgb(0x12, 0x1A, 0x33);
        static readonly Color Card2 = Color.FromArgb(0x1C, 0x27, 0x4A);
        static readonly Color Accent = Color.FromArgb(0x6C, 0x63, 0xFF);
        static readonly Color AccentDim = Color.FromArgb(0x4A, 0x44, 0xB0);
        static readonly Color Muted = Color.FromArgb(0xA6, 0xAE, 0xCF);
        static readonly Color Danger = Color.FromArgb(0xFF, 0x8A, 0x8A);

        const int W = 520, H = 410;          // размер окна в логических пикселях (96 dpi)

        readonly Mode mode;
        readonly string home;
        View screen = View.Welcome;
        bool busy;
        string installedVersion;
        string latestVersion;            // null - ещё неизвестно / не удалось
        bool latestChecked;
        string note = "";                // пояснение на экране приветствия (например, «отменено»)
        string doneText = "";
        string errorText = "";

        readonly Panel card = new Panel();
        readonly PictureBox logo = new PictureBox();
        readonly Label title = new Label();
        readonly Label body = new Label();
        readonly Panel track = new Panel();
        readonly Panel fill = new Panel();
        readonly Label status = new Label();
        readonly CheckBox launch = new CheckBox();
        readonly Button primary = new Button();
        readonly Button secondary = new Button();
        Image logoSource;
        int progress;

        public SetupForm(Mode m)
        {
            mode = m;
            home = Platform.Home;
            installedVersion = Installer.ReadInstalledVersion(home);

            Text = m == Mode.Install ? "Установка Glyphix" : "Удаление Glyphix";
            AutoScaleMode = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            MinimizeBox = true;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Bg;
            ForeColor = Color.White;
            Font = new Font("Segoe UI", 10f);
            DoubleBuffered = true;
            try { Icon = Icon.ExtractAssociatedIcon(Platform.SelfPath); } catch { }

            logoSource = LoadLogo();

            card.BackColor = Card;
            Controls.Add(card);
            logo.BackColor = Card;
            logo.SizeMode = PictureBoxSizeMode.CenterImage;
            title.ForeColor = Color.White;
            title.TextAlign = ContentAlignment.MiddleCenter;
            body.ForeColor = Muted;
            body.TextAlign = ContentAlignment.TopCenter;
            track.BackColor = Card2;
            fill.BackColor = Accent;
            track.Controls.Add(fill);
            status.ForeColor = Muted;
            status.TextAlign = ContentAlignment.MiddleCenter;
            launch.Text = "Запустить Glyphix";
            launch.Checked = true;
            launch.ForeColor = Color.White;
            launch.BackColor = Card;
            launch.FlatStyle = FlatStyle.Standard;
            StyleButton(primary, true);
            StyleButton(secondary, false);
            primary.Click += delegate { OnPrimary(); };
            secondary.Click += delegate { OnSecondary(); };
            foreach (Control c in new Control[] { logo, title, body, track, status, launch, primary, secondary })
                card.Controls.Add(c);
            foreach (Control c in new Control[] { logo, title, body, status, launch })
                c.BackColor = Card;
            AcceptButton = primary;

            Load += delegate { ApplyLayout(); ShowScreen(View.Welcome); StartLatestCheck(); };
            DpiChanged += delegate { ApplyLayout(); };
            HandleCreated += delegate { DarkTitleBar(); };
            FormClosing += delegate (object s, FormClosingEventArgs e) { if (busy) e.Cancel = true; };
        }

        // ---------------------------------------------------------------- вид
        static void StyleButton(Button b, bool isPrimary)
        {
            b.FlatStyle = FlatStyle.Flat;
            b.FlatAppearance.BorderSize = 0;
            b.FlatAppearance.MouseOverBackColor = isPrimary ? Color.FromArgb(0x85, 0x7D, 0xFF) : Color.FromArgb(0x2A, 0x38, 0x66);
            b.FlatAppearance.MouseDownBackColor = isPrimary ? AccentDim : Color.FromArgb(0x16, 0x20, 0x40);
            b.BackColor = isPrimary ? Accent : Card2;
            b.ForeColor = Color.White;
            b.Cursor = Cursors.Hand;
            b.UseVisualStyleBackColor = false;
            b.Font = new Font("Segoe UI Semibold", 10.5f);
        }

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

        void DarkTitleBar()
        {
            try
            {
                int on = 1;
                if (DwmSetWindowAttribute(Handle, 20, ref on, 4) != 0) DwmSetWindowAttribute(Handle, 19, ref on, 4);
            }
            catch { }
        }

        static Image LoadLogo()
        {
            try
            {
                using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("Glyphix.Setup.app.png"))
                {
                    if (s == null) return null;
                    using (Image img = Image.FromStream(s)) return new Bitmap(img);      // копия: поток можно закрывать
                }
            }
            catch { return null; }
        }

        int S(int v) { return (int)Math.Round(v * DeviceDpi / 96.0); }

        void ApplyLayout()
        {
            SuspendLayout();
            ClientSize = new Size(S(W), S(H));
            card.SetBounds(S(16), S(16), S(W - 32), S(H - 32));
            int cw = W - 32;                     // ширина карточки (логическая)
            int ch = H - 32;
            int pad = 36;
            logo.SetBounds(S((cw - 96) / 2), S(24), S(96), S(96));
            if (logoSource != null)
            {
                Bitmap bmp = new Bitmap(S(96), S(96));
                using (Graphics g = Graphics.FromImage(bmp))
                {
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.SmoothingMode = SmoothingMode.HighQuality;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.Clear(Card);
                    g.DrawImage(logoSource, 0, 0, bmp.Width, bmp.Height);
                }
                Image old = logo.Image;
                logo.Image = bmp;
                if (old != null) old.Dispose();
            }
            if (title.Font == null || title.Font.Size != 19f) title.Font = new Font("Segoe UI Semibold", 19f);
            if (status.Font == null || status.Font.Size != 9.5f) status.Font = new Font("Segoe UI", 9.5f);
            if (launch.Font == null || launch.Font.Size != 10f) launch.Font = new Font("Segoe UI", 10f);
            title.SetBounds(S(pad), S(128), S(cw - 2 * pad), S(40));
            FitBody();
            track.SetBounds(S(pad), S(292), S(cw - 2 * pad), S(10));
            status.SetBounds(S(pad), S(306), S(cw - 2 * pad), S(26));
            launch.SetBounds(S((cw - 190) / 2), S(292), S(190), S(28));
            primary.SetBounds(0, S(ch - 64), S(180), S(42));
            secondary.SetBounds(0, S(ch - 64), S(120), S(42));
            PlaceButtons();
            UpdateFill();
            ResumeLayout(true);
        }

        // Текст тела: от заголовка до прогресса/галочки (если видны) или до кнопок. Длинный текст (ошибка с путём к журналу,
        // несколько замечаний) не обрезается: шрифт уменьшается ступенями 10 -> 8 pt, пока текст не влезет (на любом DPI).
        static readonly float[] BodySizes = { 10f, 9.5f, 9f, 8.5f, 8f };
        readonly Dictionary<float, Font> bodyFonts = new Dictionary<float, Font>();

        void FitBody()
        {
            const int top = 174, pad = 36;
            int cw = W - 32, ch = H - 32;
            bool below = screen == View.Working || (screen == View.Done && mode == Mode.Install);      // прогресс/галочка на 292
            int bottom = below ? 286 : ch - 64 - 8;
            body.SetBounds(S(pad), S(top), S(cw - 2 * pad), S(bottom - top));
            string text = body.Text ?? "";
            Size box = new Size(Math.Max(1, body.Width - S(6)), int.MaxValue);
            Font pick = null;
            foreach (float pt in BodySizes)
            {
                Font f;
                if (!bodyFonts.TryGetValue(pt, out f)) { f = new Font("Segoe UI", pt); bodyFonts[pt] = f; }
                pick = f;
                Size need = TextRenderer.MeasureText(text, f, box, TextFormatFlags.WordBreak | TextFormatFlags.TextBoxControl | TextFormatFlags.NoPadding);
                if (need.Height <= body.Height) break;
            }
            if (body.Font != pick) body.Font = pick;
        }

        void PlaceButtons()
        {
            int cw = W - 32;
            bool two = secondary.Visible;
            int total = 180 + (two ? 12 + 120 : 0);
            int x = (cw - total) / 2;
            primary.Left = S(x);
            secondary.Left = S(x + 180 + 12);
        }

        void UpdateFill()
        {
            fill.SetBounds(0, 0, (int)(track.Width * progress / 100.0), track.Height);
        }

        void SetProgress(int pct, string text)
        {
            progress = Math.Max(0, Math.Min(100, pct));
            status.Text = text;
            UpdateFill();
        }

        // ---------------------------------------------------------------- экраны
        void ShowScreen(View s)
        {
            screen = s;
            bool working = s == View.Working;
            track.Visible = working;
            status.Visible = working;
            launch.Visible = s == View.Done && mode == Mode.Install;
            secondary.Visible = s == View.Welcome || s == View.Error;
            primary.Enabled = !working;
            secondary.Enabled = !working;
            body.ForeColor = s == View.Error ? Danger : Muted;
            secondary.Text = s == View.Error ? "Закрыть" : "Отмена";
            switch (s)
            {
                case View.Welcome:
                    if (mode == Mode.Install) { title.Text = installedVersion == null ? "Установка Glyphix" : "Glyphix уже установлен"; body.Text = WelcomeText(); primary.Text = PrimaryInstallText(); }
                    else { title.Text = "Удаление Glyphix"; body.Text = (note.Length > 0 ? note + "\n\n" : "") + "Иконки и плитки Start11 вернутся к исходным (проводник может на секунду перезапуститься), затем будут удалены Glyphix, его ярлыки и папка в профиле."; primary.Text = "Удалить"; }
                    break;
                case View.Working:
                    title.Text = mode == Mode.Install ? (installedVersion == null ? "Устанавливаю…" : "Обновляю…") : "Удаляю…";
                    body.Text = "Это займёт меньше минуты. Окно можно не трогать.";
                    SetProgress(0, "Подготовка…");
                    break;
                case View.Done:
                    title.Text = mode == Mode.Install ? "Готово" : "Glyphix удалён";
                    body.Text = doneText;
                    primary.Text = "Готово";
                    break;
                case View.Error:
                    title.Text = "Что-то пошло не так";
                    body.Text = errorText;
                    primary.Text = "Повторить";
                    break;
            }
            FitBody();
            PlaceButtons();
            primary.Focus();
        }

        string PrimaryInstallText()
        {
            if (installedVersion == null) return "Установить";
            if (latestVersion != null && latestVersion != installedVersion) return "Обновить";
            return "Переустановить";
        }

        string WelcomeText()
        {
            if (installedVersion == null)
            {
                string t = "Иконки и плитки Start11 в стиле твоего пака. Права администратора не нужны, всё ставится в папку пользователя.";
                return note.Length > 0 ? note + "\n\n" + t : t;
            }
            string v;
            if (!latestChecked) v = "Установлена версия " + installedVersion + ". Проверяю последнюю на GitHub…";
            else if (latestVersion == null) v = "Установлена версия " + installedVersion + ". Последнюю проверить не удалось (нет сети?) — можно переустановить.";
            else if (latestVersion == installedVersion) v = "Установлена версия " + installedVersion + " — это последняя. Можно переустановить, если что-то сломалось.";
            else v = "Установлена версия " + installedVersion + ", на GitHub — " + latestVersion + ".";
            return note.Length > 0 ? note + "\n\n" + v : v;
        }

        void StartLatestCheck()
        {
            if (mode != Mode.Install || installedVersion == null) { latestChecked = true; return; }
            Thread t = new Thread(delegate ()
            {
                string v = null;
                try { v = new Installer(home, Log.Write).FetchManifest().Version; }
                catch (Exception ex) { Log.Write("latest check: " + ex.Message); }
                try
                {
                    BeginInvoke((MethodInvoker)delegate
                    {
                        latestVersion = v;
                        latestChecked = true;
                        if (screen == View.Welcome) ShowScreen(View.Welcome);
                    });
                }
                catch { }
            });
            t.IsBackground = true;
            t.Start();
        }

        // ---------------------------------------------------------------- кнопки
        void OnPrimary()
        {
            if (busy) return;
            if (screen == View.Done)
            {
                if (mode == Mode.Install && launch.Checked) TryLaunch();
                Close();
                return;
            }
            StartWork();
        }

        void OnSecondary()
        {
            if (!busy) Close();
        }

        void TryLaunch()
        {
            try
            {
                if (RunningApp.IsRunning(Platform.RunningOps())) { Log.Write("launch skipped: already running"); return; }
                Platform.LaunchApp(home);
            }
            catch (Exception ex) { Log.Write("launch: " + ex); }
        }

        void StartWork()
        {
            busy = true;
            note = "";
            ShowScreen(View.Working);
            Thread t = new Thread(delegate () { Work(); });
            t.SetApartmentState(ApartmentState.STA);       // COM ярлыков
            t.IsBackground = true;
            t.Start();
        }

        // ---------------------------------------------------------------- работа в потоке
        void UiProgress(int pct, string text)
        {
            try { BeginInvoke((MethodInvoker)delegate { SetProgress(pct, text); }); } catch { }
        }

        bool Ask(string text, string caption, bool defaultYes)
        {
            bool r = false;
            try
            {
                Invoke((MethodInvoker)delegate
                {
                    r = MessageBox.Show(this, text, caption, MessageBoxButtons.YesNo, MessageBoxIcon.Question,
                        defaultYes ? MessageBoxDefaultButton.Button1 : MessageBoxDefaultButton.Button2) == DialogResult.Yes;
                });
            }
            catch { }
            return r;
        }

        // true - можно менять файлы: Glyphix не запущен или закрыт; false - пользователь отказался; иначе исключение
        bool EnsureGlyphixClosed(string question)
        {
            RunningAppOps ops = Platform.RunningOps();
            if (!RunningApp.IsRunning(ops)) return true;
            if (!Ask(question, "Glyphix", true)) return false;
            UiProgress(progress, "Закрываю Glyphix…");
            StopResult r = RunningApp.Stop(ops, 8, 3, 300);
            Log.Write("stop: closed " + r.Closed.Count + ", killed " + r.Killed.Count + ", failed " + r.Failed.Count + ", mutexOnly " + r.MutexOnly);
            if (r.Failed.Count > 0)
                throw new SetupException("Glyphix не закрывается (PID " + string.Join(", ", r.Failed.ConvertAll<string>(delegate (int p) { return p.ToString(); }).ToArray()) + "). Закрой его вручную (Диспетчер задач → powershell.exe) и нажми «Повторить». Ничего не изменено.");
            return true;
        }

        void Work()
        {
            try
            {
                if (mode == Mode.Install) DoInstall(); else DoUninstall();
            }
            catch (SetupCancelledException)
            {
                Log.Write("cancelled by user");
                Finish(delegate { note = mode == Mode.Install ? "Установка отменена, ничего не изменено." : "Удаление отменено, ничего не изменено."; ShowScreen(View.Welcome); });
            }
            catch (SetupException ex)
            {
                Log.Write("ERROR: " + ex);
                Fail(ex.Message);
            }
            catch (Exception ex)
            {
                Log.Write("ERROR: " + ex);
                Fail(Friendly(ex));
            }
        }

        internal static string Friendly(Exception ex)
        {
            if (ex is UnauthorizedAccessException || ex is IOException)
                return "Не удалось записать файлы: " + ex.Message + ". Проверь свободное место, закрой Glyphix и снова нажми «Повторить»; если не помогает — антивирус мог заблокировать папку.";
            return "Непредвиденная ошибка: " + ex.Message;
        }

        void Fail(string message)
        {
            string text = message;
            if (text.Length > 300) text = text.Substring(0, 300) + "…";
            text += "\n\nПодробности: " + Log.FilePath;
            Finish(delegate { errorText = text; ShowScreen(View.Error); });
        }

        void Finish(MethodInvoker ui)
        {
            try
            {
                BeginInvoke((MethodInvoker)delegate { busy = false; ui(); });
            }
            catch { busy = false; }
        }

        void DoInstall()
        {
            List<string> warnings = new List<string>();
            Installer inst = new Installer(home, Log.Write);
            InstallResult r = inst.Run(
                delegate (int pct, string text) { UiProgress(5 + pct * 80 / 100, text); },
                delegate (Manifest m) { return EnsureGlyphixClosed("Glyphix сейчас запущен. Закрыть Glyphix и продолжить?"); });
            UiProgress(88, "Создаю ярлыки…");
            try { Platform.CreateShortcuts(home); }
            catch (Exception ex) { Log.Write("shortcuts: " + ex); warnings.Add("Ярлыки создать не удалось — запускай Glyphix из папки " + Path.Combine(home, "app") + "."); }
            UiProgress(94, "Регистрирую удаление…");
            try { Platform.CopySelf(home); Platform.RegisterUninstall(home, r.Version); }
            catch (Exception ex) { Log.Write("register: " + ex); warnings.Add("Запись в «Приложениях и возможностях» не создана (на работу Glyphix не влияет)."); }
            UiProgress(100, "Готово");
            string t = "Glyphix " + r.Version + " установлен. Ярлык — на рабочем столе и в меню «Пуск».";
            if (r.Swap == SwapKind.FileWise) Log.Write("note: replaced file by file");
            if (warnings.Count > 0) t += "\n\n" + string.Join("\n", warnings.ToArray());
            Finish(delegate { installedVersion = r.Version; doneText = t; ShowScreen(View.Done); });
        }

        void DoUninstall()
        {
            if (!EnsureGlyphixClosed("Glyphix сейчас запущен. Закрыть Glyphix и продолжить удаление?")) throw new SetupCancelledException();
            UiProgress(10, "Возвращаю исходные иконки и плитки…");
            string output;
            int code = Platform.RunUndo(home, out output);
            Log.Write("undo exit " + code + Environment.NewLine + output);
            bool undoOk = code == 0;
            if (!undoOk)
            {
                string why = code == -1 ? "Откат не удалось выполнить." : "Откат завершился с ошибкой (код " + code + ").";
                if (!Ask(why + " Часть иконок может остаться изменённой.\n\nВсё равно удалить Glyphix? Будет удалена только программа; копии прежних иконок и данные останутся в «" + home + "».", "Glyphix", false))
                    throw new SetupCancelledException();
            }
            UiProgress(70, "Удаляю файлы…");
            List<string> notes = Platform.RemoveAll(home, !undoOk);
            foreach (string n in notes) Log.Write("note: " + n);
            string t = "Glyphix удалён, иконки возвращены к исходным.";
            if (!undoOk) t = "Glyphix удалён, но часть иконок могла остаться изменённой.";
            if (notes.Count > 0) t += "\n\n" + string.Join("\n", notes.ToArray());
            Finish(delegate { doneText = t; ShowScreen(View.Done); });
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing && logoSource != null) { logoSource.Dispose(); logoSource = null; }
            if (disposing) { foreach (Font f in bodyFonts.Values) f.Dispose(); bodyFonts.Clear(); }
            base.Dispose(disposing);
        }
    }

    // ================================================================ обновление (/update): общая работа для окна и для /S
    internal sealed class UpdateRunner
    {
        readonly string home;
        readonly int waitPid;
        readonly Action<int, string> report;
        readonly Action<string> versionKnown;
        int last;
        readonly bool launch;
        public string Warning = "";        // не критично: обновление прошло, но что-то не доделано

        public UpdateRunner(string homeDir, int pid, bool launchAfter, Action<int, string> progress, Action<string> onVersion)
        {
            launch = launchAfter;
            home = homeDir; waitPid = pid; report = progress; versionKnown = onVersion;
        }

        void Step(int pct, string text)
        {
            last = Math.Max(last, pct);          // «Повторить» и обратные скачки не должны откатывать полоску
            report(last, text);
        }

        public InstallResult Run()
        {
            Installer inst = new Installer(home, Log.Write);
            inst.ManifestReady = delegate (Manifest m) { if (versionKnown != null) versionKnown(m.Version); };
            Func<bool> alive = waitPid > 0 ? Platform.PidAlive(waitPid) : null;
            InstallResult r = inst.Run(
                delegate (int pct, string text) { Step(3 + pct * 80 / 100, text); },
                delegate (Manifest m)
                {
                    Step(85, "Жду, пока Glyphix закроется…");
                    PrepareResult pr = UpdateFlow.PrepareForSwap(Platform.RunningOps(), alive, UpdateFlow.WaitPidMs, 8, 3, 300);
                    Log.Write("prepare: exited " + pr.Exited + ", closed " + pr.Stop.Closed.Count + ", killed " + pr.Stop.Killed.Count);
                    Step(88, "Устанавливаю…");
                    return true;
                });
            Step(90, "Обновляю ярлыки…");
            try { Platform.CreateShortcuts(home, UpdateFlow.ShortcutsToWrite(Platform.ShortcutPaths(), delegate (string p) { return File.Exists(p); })); }
            catch (Exception ex) { Log.Write("shortcuts: " + ex); Warning += "Ярлыки обновить не удалось. "; }
            Step(94, "Регистрирую версию…");
            try { Platform.CopySelf(home); Platform.RegisterUninstall(home, r.Version); }
            catch (Exception ex) { Log.Write("register: " + ex); Warning += "Запись в «Приложениях и возможностях» не обновлена. "; }
            Step(97, launch ? "Запускаю Glyphix…" : "Заканчиваю…");
            try
            {
                if (!launch) { }
                else if (RunningApp.IsRunning(Platform.RunningOps())) Log.Write("launch skipped: already running");
                else Platform.LaunchApp(home);
            }
            catch (Exception ex) { Log.Write("launch: " + ex); Warning += "Glyphix не запустился сам — открой его ярлыком. "; }
            Step(100, "Готово");
            return r;
        }
    }

    // компактное окно обновления: заголовок, полоса, строка состояния; при ошибке - текст и «Повторить» / «Закрыть»
    internal sealed class UpdateForm : Form
    {
        static readonly Color Bg = Color.FromArgb(0x0B, 0x10, 0x20);
        static readonly Color Card2 = Color.FromArgb(0x1C, 0x27, 0x4A);
        static readonly Color Accent = Color.FromArgb(0x6C, 0x63, 0xFF);
        static readonly Color Muted = Color.FromArgb(0xA6, 0xAE, 0xCF);
        static readonly Color Danger = Color.FromArgb(0xFF, 0x8A, 0x8A);
        const int W = 460, HWork = 140, HError = 262;

        readonly string home;
        readonly int waitPid;
        readonly PictureBox logo = new PictureBox();
        readonly Label title = new Label();
        readonly Panel track = new Panel();
        readonly Panel fill = new Panel();
        readonly Label status = new Label();
        readonly Button retry = new Button();
        readonly Button close = new Button();
        readonly System.Windows.Forms.Timer closeTimer = new System.Windows.Forms.Timer();
        Image logoSource;
        string version = "";
        bool busy, failed, warnOnly;
        int progress;
        public int ExitCode = 1;

        public UpdateForm(int pid)
        {
            home = Platform.Home;
            waitPid = pid;
            Text = "Обновление Glyphix";
            AutoScaleMode = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            MinimizeBox = true;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Bg;
            ForeColor = Color.White;
            Font = new Font("Segoe UI", 10f);
            try { Icon = Icon.ExtractAssociatedIcon(Platform.SelfPath); } catch { }
            try
            {
                using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("Glyphix.Setup.app.png"))
                    if (s != null) using (Image img = Image.FromStream(s)) logoSource = new Bitmap(img);
            }
            catch { }
            logo.BackColor = Bg;
            logo.SizeMode = PictureBoxSizeMode.Zoom;
            title.ForeColor = Color.White;
            title.TextAlign = ContentAlignment.MiddleLeft;
            title.Font = new Font("Segoe UI Semibold", 12.5f);
            status.ForeColor = Muted;
            status.TextAlign = ContentAlignment.TopLeft;
            status.Font = new Font("Segoe UI", 9.5f);
            track.BackColor = Card2;
            fill.BackColor = Accent;
            track.Controls.Add(fill);
            StyleButton(retry, true);
            StyleButton(close, false);
            retry.Text = "Повторить";
            close.Text = "Закрыть";
            retry.Click += delegate { if (!busy) Start(); };
            close.Click += delegate { if (!busy) Close(); };
            foreach (Control c in new Control[] { logo, title, track, status, retry, close }) Controls.Add(c);
            foreach (Control c in new Control[] { title, status }) c.BackColor = Bg;
            closeTimer.Interval = 700;
            closeTimer.Tick += delegate { closeTimer.Stop(); Close(); };
            Load += delegate { Arrange(false); Start(); };
            DpiChanged += delegate { Arrange(failed); };
            HandleCreated += delegate { DarkTitleBar(); };
            FormClosing += delegate (object s, FormClosingEventArgs e) { if (busy) e.Cancel = true; };
        }

        static void StyleButton(Button b, bool primary)
        {
            b.FlatStyle = FlatStyle.Flat;
            b.FlatAppearance.BorderSize = 0;
            b.BackColor = primary ? Accent : Card2;
            b.ForeColor = Color.White;
            b.Cursor = Cursors.Hand;
            b.UseVisualStyleBackColor = false;
            b.Font = new Font("Segoe UI Semibold", 10f);
            b.Visible = false;
        }

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

        void DarkTitleBar()
        {
            try
            {
                int on = 1;
                if (DwmSetWindowAttribute(Handle, 20, ref on, 4) != 0) DwmSetWindowAttribute(Handle, 19, ref on, 4);
            }
            catch { }
        }

        int S(int v) { return (int)Math.Round(v * DeviceDpi / 96.0); }

        void Arrange(bool error)
        {
            SuspendLayout();
            ClientSize = new Size(S(W), S(error ? HError : HWork));
            logo.SetBounds(S(20), S(20), S(48), S(48));
            if (logoSource != null && logo.Image == null) logo.Image = logoSource;
            title.SetBounds(S(80), S(20), S(W - 100), S(48));
            track.SetBounds(S(20), S(84), S(W - 40), S(10));
            track.Visible = !error;
            status.SetBounds(S(20), S(error ? 84 : 102), S(W - 40), S(error ? 112 : 24));
            status.ForeColor = error ? Danger : Muted;
            retry.SetBounds(S(W - 20 - 130 - 10 - 100), S(HError - 56), S(130), S(36));
            close.SetBounds(S(W - 20 - 100), S(HError - 56), S(100), S(36));
            retry.Visible = error && !warnOnly;
            close.Visible = error;
            UpdateFill();
            ResumeLayout(true);
        }

        void UpdateFill() { fill.SetBounds(0, 0, (int)(track.Width * progress / 100.0), track.Height); }

        void SetTitle()
        {
            title.Text = version.Length > 0 ? "Обновляю Glyphix до " + version + "…" : "Обновляю Glyphix…";
        }

        void Start()
        {
            busy = true; failed = false;
            Arrange(false);
            SetTitle();
            status.Text = "Подготовка…";
            Thread t = new Thread(delegate () { Work(); });
            t.SetApartmentState(ApartmentState.STA);       // COM ярлыков
            t.IsBackground = true;
            t.Start();
        }

        void Ui(MethodInvoker m)
        {
            try { BeginInvoke(m); } catch { }
        }

        void Work()
        {
            string err = null;
            UpdateRunner run = new UpdateRunner(home, waitPid, true,
                delegate (int pct, string text) { Ui(delegate { progress = Math.Max(progress, Math.Min(100, pct)); status.Text = text; UpdateFill(); }); },
                delegate (string v) { Ui(delegate { version = v; SetTitle(); }); });
            try { run.Run(); }
            catch (SetupException ex) { Log.Write("ERROR: " + ex); err = ex.Message; }
            catch (Exception ex) { Log.Write("ERROR: " + ex); err = SetupForm.Friendly(ex); }
            Ui(delegate
            {
                busy = false;
                if (err != null)
                {
                    failed = true;
                    string text = err.Length > 300 ? err.Substring(0, 300) + "…" : err;
                    title.Text = "Не удалось обновить Glyphix";
                    status.Text = text + "\n\nТекущая версия не тронута. Подробности: " + Log.FilePath;
                    Arrange(true);
                    retry.Focus();
                    return;
                }
                ExitCode = 0;
                if (run.Warning.Length > 0)
                {
                    failed = true;
                    title.Text = "Glyphix обновлён";
                    status.Text = run.Warning.Trim() + "\n\nПодробности: " + Log.FilePath;
                    warnOnly = true;
                    Arrange(true);
                    return;
                }
                title.Text = "Glyphix обновлён" + (version.Length > 0 ? " до " + version : "");
                closeTimer.Start();
            });
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing) { closeTimer.Dispose(); if (logoSource != null) { logoSource.Dispose(); logoSource = null; } }
            base.Dispose(disposing);
        }
    }

    // ================================================================ точка входа
    internal static class Program
    {
        [STAThread]
        static int Main(string[] args)
        {
            SetupArgs a = SetupArgs.Parse(args);
            Mode mode = a.Mode == RunMode.Uninstall ? Mode.Uninstall : Mode.Install;
            Log.Start();
            Log.Write("args: mode " + a.Mode + (a.Silent ? ", silent" : "") + (a.WaitPid > 0 ? ", wait-pid " + a.WaitPid : "") + (a.BadPid ? ", bad pid ignored" : ""));
            Platform.CleanTempCopies();
            if (mode == Mode.Uninstall && !a.FromTemp)
            {
                try { if (Platform.RelaunchFromTemp()) return 0; }
                catch (Exception ex) { Log.Write("relaunch: " + ex.Message); }
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.ThreadException += delegate (object s, ThreadExceptionEventArgs e)
            {
                Log.Write("UI exception: " + e.Exception);
                if (!a.Silent) MessageBox.Show("Ошибка: " + e.Exception.Message + "\n\nПодробности: " + Log.FilePath, "Glyphix Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
            };
            bool created;
            using (Mutex single = new Mutex(true, "Local\\Glyphix.Setup", out created))
            {
                if (!created)
                {
                    Log.Write("another setup instance is running");
                    if (a.Silent) return 3;
                    MessageBox.Show("Установщик Glyphix уже запущен.", "Glyphix Setup", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return 0;
                }
                try
                {
                    if (a.Mode == RunMode.Update || (a.Silent && a.Mode == RunMode.Install)) return a.Silent ? RunSilent(a) : RunUpdateWindow(a);
                    Application.Run(new SetupForm(mode));
                    return 0;
                }
                catch (Exception ex)
                {
                    Log.Write("FATAL: " + ex);
                    if (!a.Silent) MessageBox.Show("Не удалось запустить установщик: " + ex.Message + "\n\nПодробности: " + Log.FilePath, "Glyphix Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    return 1;
                }
            }
        }

        static int RunUpdateWindow(SetupArgs a)
        {
            UpdateForm f = new UpdateForm(a.WaitPid);
            Application.Run(f);
            return f.ExitCode;
        }

        // /S: без окна; /update и установка поверх одинаково (Glyphix закрывается без вопросов). Коды: 0 - готово, 1 - ошибка
        static int RunSilent(SetupArgs a)
        {
            try
            {
                new UpdateRunner(Platform.Home, a.WaitPid, a.Mode == RunMode.Update, delegate (int p, string t) { Log.Write("progress " + p + "% " + t); }, null).Run();
                return 0;
            }
            catch (Exception ex) { Log.Write("ERROR: " + ex); return 1; }
        }
    }
}
