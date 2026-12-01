// Glyphix Setup - ядро установки БЕЗ WinForms и без Windows-специфики (его же компилирует test_setup.ps1 в pwsh).
// Манифест app/files.json, проверка путей, скачивание + sha256, подготовка app.new, подмена папки app (с откатом),
// запасной вариант «файл за файлом», безопасное удаление деревьев, остановка запущенного Glyphix (через делегаты).
// Язык: C# 7.3 (net48). Сообщения SetupException - для пользователя, на русском; подробности лежат в InnerException.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace Glyphix.Setup
{
    /// <summary>Понятная пользователю ошибка (текст на русском); технические детали - в InnerException.</summary>
    public class SetupException : Exception
    {
        public SetupException(string message) : base(message) { }
        public SetupException(string message, Exception inner) : base(message, inner) { }
    }

    /// <summary>Пользователь отказался (например, не разрешил закрыть Glyphix).</summary>
    public sealed class SetupCancelledException : Exception
    {
        public SetupCancelledException() : base("cancelled") { }
    }

    // ---------------------------------------------------------------- JSON (минимальный разбор, без зависимостей)
    public static class MiniJson
    {
        // object -> Dictionary<string, object>, array -> List<object>, string, double, bool, null
        public static object Parse(string text)
        {
            if (text == null) throw new FormatException("пустой JSON");
            int i = 0;
            SkipWs(text, ref i);
            object v = ReadValue(text, ref i, 0);
            SkipWs(text, ref i);
            if (i != text.Length) throw new FormatException("лишние данные после JSON");
            return v;
        }

        static void SkipWs(string s, ref int i)
        {
            while (i < s.Length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n')) i++;
        }

        static object ReadValue(string s, ref int i, int depth)
        {
            if (depth > 32) throw new FormatException("слишком глубокая вложенность");
            if (i >= s.Length) throw new FormatException("неожиданный конец JSON");
            char c = s[i];
            if (c == '{') return ReadObject(s, ref i, depth);
            if (c == '[') return ReadArray(s, ref i, depth);
            if (c == '"') return ReadString(s, ref i);
            if (c == 't') { Expect(s, ref i, "true"); return true; }
            if (c == 'f') { Expect(s, ref i, "false"); return false; }
            if (c == 'n') { Expect(s, ref i, "null"); return null; }
            return ReadNumber(s, ref i);
        }

        static void Expect(string s, ref int i, string word)
        {
            if (string.CompareOrdinal(s, i, word, 0, word.Length) != 0) throw new FormatException("неожиданный текст в позиции " + i);
            i += word.Length;
        }

        static readonly Regex NumRe = new Regex(@"\G-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?", RegexOptions.CultureInvariant);

        static object ReadNumber(string s, ref int i)
        {
            Match m = NumRe.Match(s, i);
            if (!m.Success || m.Length == 0) throw new FormatException("неожиданный символ в позиции " + i);
            i += m.Length;
            return double.Parse(m.Value, NumberStyles.Float, CultureInfo.InvariantCulture);
        }

        static string ReadString(string s, ref int i)
        {
            i++; // opening quote
            StringBuilder sb = new StringBuilder();
            while (true)
            {
                if (i >= s.Length) throw new FormatException("строка не закрыта");
                char c = s[i++];
                if (c == '"') break;
                if (c < ' ') throw new FormatException("управляющий символ в строке");
                if (c != '\\') { sb.Append(c); continue; }
                if (i >= s.Length) throw new FormatException("строка не закрыта");
                char e = s[i++];
                switch (e)
                {
                    case '"': sb.Append('"'); break;
                    case '\\': sb.Append('\\'); break;
                    case '/': sb.Append('/'); break;
                    case 'b': sb.Append('\b'); break;
                    case 'f': sb.Append('\f'); break;
                    case 'n': sb.Append('\n'); break;
                    case 'r': sb.Append('\r'); break;
                    case 't': sb.Append('\t'); break;
                    case 'u':
                        if (i + 4 > s.Length) throw new FormatException("плохая escape-последовательность");
                        int code;
                        if (!int.TryParse(s.Substring(i, 4), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out code))
                            throw new FormatException("плохая escape-последовательность");
                        sb.Append((char)code);
                        i += 4;
                        break;
                    default: throw new FormatException("плохая escape-последовательность");
                }
            }
            return sb.ToString();
        }

        static List<object> ReadArray(string s, ref int i, int depth)
        {
            i++;
            List<object> list = new List<object>();
            SkipWs(s, ref i);
            if (i < s.Length && s[i] == ']') { i++; return list; }
            while (true)
            {
                SkipWs(s, ref i);
                list.Add(ReadValue(s, ref i, depth + 1));
                SkipWs(s, ref i);
                if (i >= s.Length) throw new FormatException("массив не закрыт");
                if (s[i] == ',') { i++; continue; }
                if (s[i] == ']') { i++; return list; }
                throw new FormatException("ожидалась запятая или ] в позиции " + i);
            }
        }

        static Dictionary<string, object> ReadObject(string s, ref int i, int depth)
        {
            i++;
            Dictionary<string, object> d = new Dictionary<string, object>(StringComparer.Ordinal);
            SkipWs(s, ref i);
            if (i < s.Length && s[i] == '}') { i++; return d; }
            while (true)
            {
                SkipWs(s, ref i);
                if (i >= s.Length || s[i] != '"') throw new FormatException("ожидалось имя поля в позиции " + i);
                string key = ReadString(s, ref i);
                SkipWs(s, ref i);
                if (i >= s.Length || s[i] != ':') throw new FormatException("ожидалось : в позиции " + i);
                i++;
                SkipWs(s, ref i);
                object v = ReadValue(s, ref i, depth + 1);
                if (d.ContainsKey(key)) throw new FormatException("повтор поля " + key);
                d[key] = v;
                SkipWs(s, ref i);
                if (i >= s.Length) throw new FormatException("объект не закрыт");
                if (s[i] == ',') { i++; continue; }
                if (s[i] == '}') { i++; return d; }
                throw new FormatException("ожидалась запятая или } в позиции " + i);
            }
        }
    }

    // ---------------------------------------------------------------- пути из манифеста
    public static class PathRules
    {
        static readonly Regex SegmentRe = new Regex(@"^[A-Za-z0-9_][A-Za-z0-9._-]{0,63}$", RegexOptions.CultureInvariant);
        static readonly Regex DeviceRe = new Regex(@"^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        /// <summary>
        /// Путь вида "app/assets/app.ico": относительный, внутри app/, только / как разделитель, сегменты из [A-Za-z0-9._-]
        /// (без ведущей точки и без точки в конце), без "..", ":", "~", зарезервированных имён Windows. rel - часть после "app/".
        /// </summary>
        public static bool TryValidate(string path, out string rel, out string reason)
        {
            rel = null;
            reason = null;
            if (string.IsNullOrEmpty(path)) { reason = "пустой путь"; return false; }
            if (path.Length > 200) { reason = "слишком длинный путь"; return false; }
            if (!path.StartsWith("app/", StringComparison.Ordinal)) { reason = "путь не внутри app/"; return false; }
            string tail = path.Substring(4);
            string[] segs = tail.Split('/');
            if (segs.Length > 6) { reason = "слишком глубокая вложенность"; return false; }
            foreach (string seg in segs)
            {
                if (seg.Length == 0) { reason = "пустой сегмент пути"; return false; }
                if (!SegmentRe.IsMatch(seg)) { reason = "недопустимое имя «" + Shorten(seg) + "»"; return false; }
                if (seg.EndsWith(".", StringComparison.Ordinal)) { reason = "имя заканчивается точкой"; return false; }
                int dot = seg.IndexOf('.');
                string stem = dot < 0 ? seg : seg.Substring(0, dot);
                if (DeviceRe.IsMatch(stem)) { reason = "зарезервированное имя Windows"; return false; }
            }
            rel = tail;
            return true;
        }

        static string Shorten(string s)
        {
            return s.Length > 40 ? s.Substring(0, 40) + "…" : s;
        }
    }

    // ---------------------------------------------------------------- манифест
    public sealed class ManifestFile
    {
        public string Path;     // как в манифесте: app/...
        public string Rel;      // внутри app, разделитель /
        public string Sha256;   // 64 hex, нижний регистр
        public long Size;
    }

    public sealed class Manifest
    {
        public const int MaxFiles = 500;
        public const long MaxFileSize = 64L * 1024 * 1024;
        public const long MaxTotalSize = 200L * 1024 * 1024;
        // без этих файлов приложение не запустится: манифест без них считаем повреждённым
        public static readonly string[] RequiredRel = { "Glyphix.ps1", "Engine.ps1", "MainWindow.xaml", "launch.vbs", "version.txt", "assets/app.ico" };
        static readonly Regex VersionRe = new Regex(@"^[0-9A-Za-z][0-9A-Za-z.+_-]{0,31}$", RegexOptions.CultureInvariant);
        static readonly Regex ShaRe = new Regex(@"^[0-9a-f]{64}$", RegexOptions.CultureInvariant);

        public string Version;
        public List<ManifestFile> Files = new List<ManifestFile>();

        public long TotalSize
        {
            get { long t = 0; foreach (ManifestFile f in Files) t += f.Size; return t; }
        }

        public static bool IsValidVersion(string v)
        {
            return v != null && VersionRe.IsMatch(v);
        }

        public static Manifest Parse(string json)
        {
            try
            {
                if (json != null && json.Length > 0 && json[0] == '﻿') json = json.Substring(1);
                Dictionary<string, object> root = MiniJson.Parse(json) as Dictionary<string, object>;
                if (root == null) throw new FormatException("корень не объект");
                object ov;
                if (!root.TryGetValue("version", out ov) || !(ov is string) || !IsValidVersion((string)ov)) throw new FormatException("нет корректного поля version");
                object of;
                List<object> files = root.TryGetValue("files", out of) ? of as List<object> : null;
                if (files == null || files.Count == 0) throw new FormatException("нет списка files");
                if (files.Count > MaxFiles) throw new FormatException("слишком много файлов");

                Manifest m = new Manifest();
                m.Version = (string)ov;
                HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                long total = 0;
                foreach (object item in files)
                {
                    Dictionary<string, object> e = item as Dictionary<string, object>;
                    if (e == null) throw new FormatException("элемент files не объект");
                    object op, osha, osz;
                    if (!e.TryGetValue("path", out op) || !(op is string)) throw new FormatException("у файла нет path");
                    string rel, why;
                    if (!PathRules.TryValidate((string)op, out rel, out why)) throw new FormatException("недопустимый путь «" + Printable((string)op) + "»: " + why);
                    if (!e.TryGetValue("sha256", out osha) || !(osha is string) || !ShaRe.IsMatch((string)osha)) throw new FormatException("у файла " + rel + " нет корректного sha256");
                    if (!e.TryGetValue("size", out osz) || !(osz is double)) throw new FormatException("у файла " + rel + " нет size");
                    double dz = (double)osz;
                    if (dz < 0 || dz > MaxFileSize || Math.Floor(dz) != dz) throw new FormatException("недопустимый размер файла " + rel);
                    if (!seen.Add(rel)) throw new FormatException("файл указан дважды: " + rel);
                    total += (long)dz;
                    if (total > MaxTotalSize) throw new FormatException("слишком большой общий размер");
                    m.Files.Add(new ManifestFile { Path = (string)op, Rel = rel, Sha256 = (string)osha, Size = (long)dz });
                }
                // файл не может одновременно быть папкой другого файла
                foreach (ManifestFile f in m.Files)
                {
                    string prefix = f.Rel + "/";
                    foreach (string other in seen)
                        if (other.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) throw new FormatException("путь " + f.Rel + " одновременно файл и папка");
                }
                foreach (string req in RequiredRel)
                    if (!seen.Contains(req)) throw new FormatException("в списке нет обязательного файла " + req);
                return m;
            }
            catch (FormatException ex)
            {
                throw new SetupException("Список файлов на GitHub повреждён или имеет неожиданный формат (" + ex.Message + "). Ничего не установлено. Попробуй позже; если не пройдёт — напиши автору.", ex);
            }
        }

        static string Printable(string s)
        {
            StringBuilder sb = new StringBuilder();
            foreach (char c in s.Length > 60 ? s.Substring(0, 60) : s) sb.Append(c < ' ' ? '?' : c);
            return sb.ToString();
        }
    }

    // ---------------------------------------------------------------- файловые утилиты
    public static class FsUtil
    {
        public static string NormPath(string p)
        {
            string f = Path.GetFullPath(p);
            string r = Path.GetPathRoot(f);
            if (f.Length > r.Length) f = f.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            return f;
        }

        /// <summary>path строго внутри dir (полные пути, без учёта регистра).</summary>
        public static bool IsInside(string path, string dir)
        {
            string d = NormPath(dir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
            return NormPath(path).StartsWith(d, StringComparison.OrdinalIgnoreCase);
        }

        public static bool IsReparsePoint(string path)
        {
            try { return (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0; }
            catch (FileNotFoundException) { return false; }
            catch (DirectoryNotFoundException) { return false; }
        }

        public static string Sha256File(string path)
        {
            using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (SHA256 sha = SHA256.Create())
                return Hex(sha.ComputeHash(fs));
        }

        public static string Hex(byte[] b)
        {
            StringBuilder sb = new StringBuilder(b.Length * 2);
            foreach (byte x in b) sb.Append(x.ToString("x2", CultureInfo.InvariantCulture));
            return sb.ToString();
        }

        public static bool IsTransientIo(Exception ex)
        {
            for (Exception e = ex; e != null; e = e.InnerException)
                if (e is IOException || e is UnauthorizedAccessException) return true;
            return false;
        }

        /// <summary>
        /// Удалить дерево, НЕ заходя в junction/symlink (ссылка удаляется сама, цель не трогается). keep(path)==true - файл не удалять
        /// (запущенный сам-установщик). Возвращает true, если папка dir удалена полностью.
        /// </summary>
        public static bool SafeDeleteTree(string dir, Func<string, bool> keep)
        {
            if (!Directory.Exists(dir) && !IsLinkOnly(dir)) return true;
            if (IsReparsePoint(dir)) return DeleteLink(dir);
            bool clean = true;
            foreach (string f in Directory.GetFiles(dir))
            {
                if (keep != null && keep(f)) { clean = false; continue; }
                // у ссылки-файла атрибуты не трогаем: SetFileAttributes идёт по ссылке и менял бы чужой файл
                if (!IsReparsePoint(f)) { try { File.SetAttributes(f, FileAttributes.Normal); } catch { } }
                try { File.Delete(f); } catch { clean = false; }
            }
            foreach (string d in Directory.GetDirectories(dir))
            {
                if (IsReparsePoint(d)) { if (!DeleteLink(d)) clean = false; }
                else if (!SafeDeleteTree(d, keep)) clean = false;
            }
            if (!clean) return false;
            try { Directory.Delete(dir, false); return true; } catch { return false; }
        }

        static bool IsLinkOnly(string p)
        {
            try { return (File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0; } catch { return false; }
        }

        static bool DeleteLink(string p)
        {
            try { Directory.Delete(p, false); return true; } catch { }
            try { File.Delete(p); return true; } catch { return false; }
        }

        /// <summary>Относительные пути всех файлов (разделитель /), в ссылки-папки не заходим.</summary>
        public static List<string> RelFiles(string dir)
        {
            List<string> res = new List<string>();
            if (Directory.Exists(dir) && !IsReparsePoint(dir)) Walk(dir, "", res);
            return res;
        }

        static void Walk(string dir, string prefix, List<string> res)
        {
            foreach (string f in Directory.GetFiles(dir)) res.Add(prefix + Path.GetFileName(f));
            foreach (string d in Directory.GetDirectories(dir))
                if (!IsReparsePoint(d)) Walk(d, prefix + Path.GetFileName(d) + "/", res);
        }

        public static string Combine(string root, string rel)
        {
            return Path.Combine(root, rel.Replace('/', Path.DirectorySeparatorChar));
        }
    }

    // ---------------------------------------------------------------- остановка запущенного Glyphix
    public sealed class RunningAppOps
    {
        public Func<IList<int>> GetPids;       // powershell/pwsh, исполняющие Glyphix.ps1 / ShadowIcons.ps1
        public Func<bool> MutexHeld;           // жив ли Local\Glyphix.App
        public Action<IList<int>> Close;       // вежливо: CloseMainWindow
        public Action<int> Kill;               // жёстко (это наше приложение)
    }

    public sealed class StopResult
    {
        public List<int> Closed = new List<int>();
        public List<int> Killed = new List<int>();
        public List<int> Failed = new List<int>();
        public bool MutexOnly;
    }

    public static class RunningApp
    {
        static readonly Regex CmdRe = new Regex(@"(^|[\\/""'\s])(Glyphix|ShadowIcons)\.ps1([""'\s]|$)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        public static bool IsGlyphixCommandLine(string commandLine)
        {
            return !string.IsNullOrEmpty(commandLine) && CmdRe.IsMatch(commandLine);
        }

        public static bool IsRunning(RunningAppOps ops)
        {
            IList<int> pids = ops.GetPids();
            return (pids != null && pids.Count > 0) || ops.MutexHeld();
        }

        /// <summary>Попросить закрыться, ждать до graceSec, остаток - Kill. Как Stop-GlyphixRunning в install.ps1.</summary>
        public static StopResult Stop(RunningAppOps ops, int graceSec, int killWaitSec, int sleepMs)
        {
            StopResult res = new StopResult();
            List<int> first = new List<int>(ops.GetPids() ?? new List<int>());
            if (first.Count == 0 && !ops.MutexHeld()) return res;
            if (first.Count > 0) { try { ops.Close(first); } catch { } }
            List<int> left = first;
            System.Diagnostics.Stopwatch sw = System.Diagnostics.Stopwatch.StartNew();
            while (true)
            {
                left = new List<int>(ops.GetPids() ?? new List<int>());
                if (left.Count == 0 && !ops.MutexHeld()) break;
                if (sw.Elapsed.TotalSeconds >= graceSec) break;
                Thread.Sleep(sleepMs);
            }
            foreach (int p in first) if (!left.Contains(p)) res.Closed.Add(p);
            if (left.Count > 0)
            {
                List<int> killed = new List<int>();
                foreach (int p in left) { try { ops.Kill(p); killed.Add(p); } catch { } }
                sw.Reset(); sw.Start();
                while (true)
                {
                    left = new List<int>(ops.GetPids() ?? new List<int>());
                    if (left.Count == 0 && !ops.MutexHeld()) break;
                    if (sw.Elapsed.TotalSeconds >= killWaitSec) break;
                    Thread.Sleep(sleepMs);
                }
                foreach (int p in killed) if (!left.Contains(p)) res.Killed.Add(p);
                res.Failed.AddRange(left);
            }
            res.MutexOnly = res.Failed.Count == 0 && left.Count == 0 && ops.MutexHeld();
            return res;
        }
    }

    // ---------------------------------------------------------------- командная строка
    public enum RunMode { Install, Uninstall, Update }

    /// <summary>
    /// Разбор аргументов. Понимаются ТОЛЬКО: /update, /wait-pid N (или /wait-pid=N), /S (/silent), /uninstall, /fromtemp; всё остальное игнорируется.
    /// /update: компактное окно обновления (без мастера), ждёт завершения процесса N (приложение, запустившее обновление).
    /// /S: без окна (установка и обновление; для /uninstall не действует). Некорректный pid (не число, &lt;= 0) игнорируется - WaitPid = 0.
    /// </summary>
    public sealed class SetupArgs
    {
        public RunMode Mode = RunMode.Install;
        public bool FromTemp;
        public bool Silent;
        public int WaitPid;
        public bool BadPid;

        public static SetupArgs Parse(string[] args)
        {
            SetupArgs r = new SetupArgs();
            bool uninstall = false, update = false;
            if (args == null) return r;
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i] ?? "";
                if (string.Equals(a, "/uninstall", StringComparison.OrdinalIgnoreCase)) uninstall = true;
                else if (string.Equals(a, "/fromtemp", StringComparison.OrdinalIgnoreCase)) r.FromTemp = true;
                else if (string.Equals(a, "/update", StringComparison.OrdinalIgnoreCase)) update = true;
                else if (string.Equals(a, "/S", StringComparison.OrdinalIgnoreCase) || string.Equals(a, "/silent", StringComparison.OrdinalIgnoreCase)) r.Silent = true;
                else if (string.Equals(a, "/wait-pid", StringComparison.OrdinalIgnoreCase) || a.StartsWith("/wait-pid=", StringComparison.OrdinalIgnoreCase))
                {
                    string v = a.Length > 9 && a[9] == '=' ? a.Substring(10) : (i + 1 < args.Length ? args[++i] : "");
                    int pid;
                    if (int.TryParse(v, NumberStyles.None, CultureInfo.InvariantCulture, out pid) && pid > 0) r.WaitPid = pid; else r.BadPid = true;
                }
            }
            r.Mode = uninstall ? RunMode.Uninstall : (update ? RunMode.Update : RunMode.Install);
            if (r.Mode == RunMode.Uninstall) r.Silent = false;       // удаление всегда с окном и подтверждением
            if (r.Mode != RunMode.Update) r.WaitPid = 0;
            return r;
        }
    }

    // ---------------------------------------------------------------- режим /update: решения без WinForms и Windows
    public sealed class PrepareResult
    {
        public bool Exited;            // приложение завершилось само за отведённое время
        public StopResult Stop;        // что пришлось сделать после этого (null - ничего не запущено)
    }

    public static class UpdateFlow
    {
        public const int WaitPidMs = 20000;

        /// <summary>Ждать, пока isAlive() не вернёт false, но не дольше timeoutMs. true - процесс завершился.</summary>
        public static bool WaitForExit(Func<bool> isAlive, int timeoutMs, int sleepMs)
        {
            System.Diagnostics.Stopwatch sw = System.Diagnostics.Stopwatch.StartNew();
            while (true)
            {
                bool alive;
                try { alive = isAlive(); } catch { alive = false; }      // не удалось спросить - считаем завершившимся
                if (!alive) return true;
                if (sw.ElapsedMilliseconds >= timeoutMs) return false;
                Thread.Sleep(sleepMs);
            }
        }

        /// <summary>
        /// Перед подменой app\: ждём процесс, запустивший обновление (до waitMs; pidAlive == null - не ждём), затем «обычная» остановка
        /// запущенного Glyphix (вежливо, потом жёстко) - без вопросов пользователю. Не удалось остановить - SetupException (файлы не тронуты).
        /// </summary>
        public static PrepareResult PrepareForSwap(RunningAppOps ops, Func<bool> pidAlive, int waitMs, int graceSec, int killSec, int sleepMs)
        {
            PrepareResult r = new PrepareResult();
            r.Exited = pidAlive == null || WaitForExit(pidAlive, waitMs, sleepMs);
            r.Stop = RunningApp.Stop(ops, graceSec, killSec, sleepMs);
            if (r.Stop.Failed.Count > 0)
            {
                List<string> ids = new List<string>();
                foreach (int p in r.Stop.Failed) ids.Add(p.ToString(CultureInfo.InvariantCulture));
                throw new SetupException("Glyphix не закрывается (PID " + string.Join(", ", ids.ToArray()) + "). Закрой его вручную (Диспетчер задач → powershell.exe) и нажми «Повторить». Ничего не изменено.");
            }
            return r;
        }

        /// <summary>
        /// Какие ярлыки писать при обновлении: те, что уже есть (владелец мог убрать ярлык с рабочего стола - не навязываем);
        /// ни одного нет (приложение ставили не установщиком) - все.
        /// </summary>
        public static List<string> ShortcutsToWrite(IList<string> paths, Func<string, bool> exists)
        {
            List<string> have = new List<string>();
            foreach (string p in paths) if (exists(p)) have.Add(p);
            return have.Count > 0 ? have : new List<string>(paths);
        }
    }

    // ---------------------------------------------------------------- установщик
    public enum SwapKind { DirectorySwap, FileWise }

    public sealed class InstallResult
    {
        public string Version;
        public int FileCount;
        public long TotalSize;
        public SwapKind Swap;
    }

    public sealed class Installer
    {
        public const string DefaultBaseUrl = "https://raw.githubusercontent.com/F1KS-FK/glyphix/main/";
        // запасной источник (raw.githubusercontent.com часто недоступен из РФ); проверки sha256 те же - манифест и файлы с зеркала равноправны
        public const string MirrorBaseUrl = "https://cdn.jsdelivr.net/gh/F1KS-FK/glyphix@main/";
        // третий источник: файлы последнего релиза GitHub. Вложений-папок в релизах нет, поэтому имя файла - только последний сегмент пути
        // (app/assets/app.ico -> app.ico, app/files.json -> files.json); коллизию имён поймает sha256. Пока релизов нет - 404, источник пропускается.
        public const string ReleasesBaseUrl = "https://github.com/F1KS-FK/glyphix/releases/latest/download/";
        public const string ManifestRelUrl = "app/files.json";
        const int MaxManifestBytes = 1024 * 1024;

        readonly string home, app, appNew, appOld;
        readonly string[] sources;      // [основной, зеркало, релизы]; в тестах зеркала/релизов может не быть
        readonly bool[] flat;           // true - плоское пространство имён (вложения релиза)
        int preferred;                  // источник, с которого пришёл манифест: файлы сначала берём с него
        readonly Action<string> log;

        // тестовые «ручки» (internal: из командной строки/окружения не задаются)
        internal int RetryDelayMs = 3000;
        internal int BusyTimeoutMs = 3000;
        internal int NetTimeoutMs = 30000;
        internal Action<string, string> DirMover = delegate (string a, string b) { Directory.Move(a, b); };

        /// <summary>Вызывается, когда манифест получен и проверен (окно обновления показывает «до X.Y.Z»).</summary>
        public Action<Manifest> ManifestReady;

        public Installer(string homeDir, Action<string> logger) : this(homeDir, DefaultBaseUrl, MirrorBaseUrl, ReleasesBaseUrl, logger) { }

        // Адрес источника - ТОЛЬКО так (для тестов); в exe всегда DefaultBaseUrl + MirrorBaseUrl + ReleasesBaseUrl.
        internal Installer(string homeDir, string baseUrlForTests, Action<string> logger) : this(homeDir, baseUrlForTests, null, null, logger) { }

        internal Installer(string homeDir, string baseUrlForTests, string mirrorUrlForTests, Action<string> logger) : this(homeDir, baseUrlForTests, mirrorUrlForTests, null, logger) { }

        internal Installer(string homeDir, string baseUrlForTests, string mirrorUrlForTests, string releasesUrlForTests, Action<string> logger)
        {
            home = FsUtil.NormPath(homeDir);
            app = Path.Combine(home, "app");
            appNew = Path.Combine(home, "app.new");
            appOld = Path.Combine(home, "app.old");
            List<string> src = new List<string>();
            List<bool> fl = new List<bool>();
            string[] urls = new string[] { baseUrlForTests, mirrorUrlForTests, releasesUrlForTests };
            for (int k = 0; k < urls.Length; k++)
            {
                string u = urls[k];
                if (string.IsNullOrEmpty(u)) continue;
                src.Add(u.EndsWith("/", StringComparison.Ordinal) ? u : u + "/");
                fl.Add(k == 2);
            }
            sources = src.ToArray();
            flat = fl.ToArray();
            log = logger ?? delegate (string s) { };
        }

        // порядок источников для очередной загрузки: сначала тот, что отдал манифест
        int[] SourceOrder()
        {
            List<int> o = new List<int>();
            o.Add(preferred);
            for (int k = 0; k < sources.Length; k++) if (k != preferred) o.Add(k);
            return o.ToArray();
        }

        static string Host(string url)
        {
            try { return new Uri(url).Host; } catch { return url; }
        }

        public string HomeDir { get { return home; } }
        public string AppDir { get { return app; } }

        public static string ReadInstalledVersion(string homeDir)
        {
            try
            {
                string f = Path.Combine(Path.Combine(homeDir, "app"), "version.txt");
                if (!File.Exists(f)) return null;
                string v = File.ReadAllText(f, Encoding.UTF8).Trim();
                if (v.Length > 0 && v[0] == '﻿') v = v.Substring(1);
                return Manifest.IsValidVersion(v) ? v : null;
            }
            catch { return null; }
        }

        public static bool IsInstalled(string homeDir)
        {
            return File.Exists(Path.Combine(Path.Combine(homeDir, "app"), "Glyphix.ps1"));
        }

        // ------------------------------------------------ скачивание
        static void EnableTls()
        {
            try { ServicePointManager.SecurityProtocol = ServicePointManager.SecurityProtocol | (SecurityProtocolType)3072; }   // TLS 1.2
            catch { }
        }

        /// <summary>Имя вложения релиза для пути из манифеста: последний сегмент.</summary>
        public static string ReleaseAssetName(string path)
        {
            int i = path.LastIndexOf('/');
            return i < 0 ? path : path.Substring(i + 1);
        }

        string UrlFor(int src, string rel)
        {
            if (flat[src]) return sources[src] + ReleaseAssetName(rel);
            return sources[src] + rel + "?cb=" + DateTime.UtcNow.Ticks.ToString(CultureInfo.InvariantCulture);
        }

        // выкачать url в dest; не больше maxBytes; sha256 считается на лету
        long Download(string url, Stream dest, long maxBytes, SHA256 sha, Action<int> onBytes)
        {
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
            req.UserAgent = "Glyphix-Setup";
            req.Headers[HttpRequestHeader.CacheControl] = "no-cache";
            req.Timeout = NetTimeoutMs;
            req.ReadWriteTimeout = NetTimeoutMs;
            req.AllowAutoRedirect = true;
            req.MaximumAutomaticRedirections = 3;
            try { if (req.Proxy != null) req.Proxy.Credentials = CredentialCache.DefaultCredentials; } catch { }      // прокси с авторизацией Windows
            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
            {
                if (url.StartsWith("https://", StringComparison.OrdinalIgnoreCase) && resp.ResponseUri.Scheme != Uri.UriSchemeHttps)
                    throw new IOException("ответ пришёл не по https: " + resp.ResponseUri.Scheme);
                if (resp.ContentLength > maxBytes) throw new IOException("файл больше ожидаемого (" + resp.ContentLength + " > " + maxBytes + ")");
                long total = 0;
                byte[] buf = new byte[81920];
                using (Stream s = resp.GetResponseStream())
                {
                    int n;
                    while ((n = s.Read(buf, 0, buf.Length)) > 0)
                    {
                        total += n;
                        if (total > maxBytes) throw new IOException("файл больше ожидаемого (> " + maxBytes + ")");
                        dest.Write(buf, 0, n);
                        if (sha != null) sha.TransformBlock(buf, 0, n, null, 0);
                        if (onBytes != null) onBytes(n);
                    }
                }
                if (sha != null) sha.TransformFinalBlock(buf, 0, 0);
                if (resp.ContentLength >= 0 && total != resp.ContentLength) throw new IOException("обрыв загрузки: получено " + total + " из " + resp.ContentLength);
                return total;
            }
        }

        string NetMessage(Exception ex, string what)
        {
            WebException we = ex as WebException;
            if (we != null)
            {
                HttpWebResponse r = we.Response as HttpWebResponse;
                if (r != null)
                {
                    int code = (int)r.StatusCode;
                    if (code == 404) return "На GitHub не найден файл «" + what + "». Возможно, версия ещё публикуется или репозиторий изменился. Попробуй через минуту.";
                    if (code == 403 || code == 429) return "GitHub временно отказал в доступе (код " + code + "). Подожди несколько минут и повтори.";
                    return "GitHub ответил ошибкой " + code + " на запрос «" + what + "». Попробуй позже.";
                }
                if (we.Status == WebExceptionStatus.Timeout) return "GitHub не отвечает (таймаут) при загрузке «" + what + "». Проверь интернет и повтори.";
                return "Нет соединения с GitHub (raw.githubusercontent.com" + (sources.Length > 1 ? " и зеркало cdn.jsdelivr.net" : "") + (sources.Length > 2 ? ", релизы github.com" : "") + "). Проверь интернет, VPN/прокси или антивирус и нажми «Повторить».";
            }
            return "Не удалось скачать «" + what + "»: " + ex.Message;
        }

        // попыток на источник: основной - 3 (сеть до GitHub из РФ «мигает»), зеркало - 2
        int AttemptsFor(int src) { return src == 0 ? 3 : 2; }

        /// <summary>Манифест: основной источник (до 3 попыток), затем зеркало. Повреждённый/чужой ответ - тоже повод взять зеркало.</summary>
        public Manifest FetchManifest()
        {
            EnableTls();
            Exception firstErr = null;
            foreach (int src in SourceOrder())
            {
                for (int attempt = 1; attempt <= AttemptsFor(src); attempt++)
                {
                    try
                    {
                        log("GET " + Host(sources[src]) + " " + ManifestRelUrl + " (attempt " + attempt + ")");
                        byte[] data;
                        using (MemoryStream ms = new MemoryStream())
                        {
                            Download(UrlFor(src, ManifestRelUrl), ms, MaxManifestBytes, null, null);
                            data = ms.ToArray();
                        }
                        string text;
                        try { text = new UTF8Encoding(false, true).GetString(data); }
                        catch (Exception ex) { throw new SetupException("Список файлов на GitHub в неверной кодировке. Ничего не установлено.", ex); }
                        Manifest m = Manifest.Parse(text);
                        preferred = src;
                        if (ManifestReady != null) { try { ManifestReady(m); } catch { } }
                        log("manifest from " + Host(sources[src]) + ": version " + m.Version + ", files " + m.Files.Count + ", bytes " + m.TotalSize);
                        return m;
                    }
                    catch (Exception ex)
                    {
                        log("manifest " + Host(sources[src]) + " attempt " + attempt + ": " + ex.Message);
                        if (firstErr == null) firstErr = ex;
                        if (ex is SetupException) break;          // формат/кодировка: повтор с того же адреса не поможет - к следующему источнику
                        if (Is404(ex)) break;
                        if (attempt < AttemptsFor(src)) Thread.Sleep(RetryDelayMs);
                    }
                }
            }
            // сообщение - по первой (основной) ошибке: она понятнее пользователю
            if (firstErr is SetupException) throw firstErr;
            throw new SetupException(NetMessage(firstErr, ManifestRelUrl), firstErr);
        }

        static bool Is404(Exception ex)
        {
            WebException we = ex as WebException;
            HttpWebResponse r = we == null ? null : we.Response as HttpWebResponse;
            return r != null && r.StatusCode == HttpStatusCode.NotFound;
        }

        // ------------------------------------------------ папки
        void CheckLayout()
        {
            foreach (string d in new string[] { home, app, appNew, appOld })
            {
                if ((Directory.Exists(d) || File.Exists(d)) && FsUtil.IsReparsePoint(d))
                    throw new SetupException("Папка «" + d + "» — это ссылка (junction/symlink). Из соображений безопасности установка в такую папку отменена. Удали ссылку и повтори. Ничего не изменено.");
            }
            if (File.Exists(app)) throw new SetupException("На месте папки «" + app + "» лежит файл. Удали его и повтори.");
        }

        /// <summary>Остатки прерванной установки: недоделанная подмена откатывается, app.new/app.old и старые *.tmp удаляются.</summary>
        public void RepairLeftovers()
        {
            if (!Directory.Exists(home)) return;
            if (!Directory.Exists(app) && Directory.Exists(appOld))
            {
                Directory.Move(appOld, app);
                log("repair: restored app from app.old");
            }
            foreach (string d in new string[] { appNew, appOld })
            {
                if (Directory.Exists(d) || FsUtil.IsReparsePoint(d))
                {
                    FsUtil.SafeDeleteTree(d, null);
                    log("repair: removed " + d);
                }
            }
            DateTime limit = DateTime.UtcNow.AddMinutes(-10);
            foreach (string rel in FsUtil.RelFiles(app))
            {
                if (!rel.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase)) continue;
                string f = FsUtil.Combine(app, rel);
                try { if (File.GetLastWriteTimeUtc(f) < limit) File.Delete(f); } catch { }
            }
        }

        // ------------------------------------------------ шаг 1: скачать и проверить
        /// <summary>Всё скачивается в app.new и проверяется (размер + sha256). Папка app не трогается.</summary>
        public void Stage(Manifest m, Action<int, string> progress)
        {
            if (progress == null) progress = delegate (int p, string t) { };
            long total = m.TotalSize;
            long done = 0;
            int idx = 0;
            Directory.CreateDirectory(appNew);
            foreach (ManifestFile f in m.Files)
            {
                idx++;
                string dest = FsUtil.Combine(appNew, f.Rel);
                if (!FsUtil.IsInside(dest, appNew)) throw new SetupException("Недопустимый путь в списке файлов: " + f.Path);
                Directory.CreateDirectory(Path.GetDirectoryName(dest));
                string label = "Скачиваю файлы (" + idx + " из " + m.Files.Count + ")…";
                long before = done;
                Exception firstNet = null;
                string lastProblem = null;
                bool ok = false;
                foreach (int src in SourceOrder())
                {
                    for (int attempt = 1; attempt <= 2 && !ok; attempt++)
                    {
                        done = before;
                        string problem = null;
                        try
                        {
                            using (SHA256 sha = SHA256.Create())
                            {
                                long got;
                                using (FileStream fs = new FileStream(dest, FileMode.Create, FileAccess.Write, FileShare.None))
                                    got = Download(UrlFor(src, f.Path), fs, f.Size, sha, delegate (int n)
                                    {
                                        done += n;
                                        progress(total > 0 ? (int)(Math.Min(done, before + f.Size) * 100 / total) : 100, label);
                                    });
                                if (got != f.Size) problem = "размер " + got + " вместо " + f.Size;
                                else if (FsUtil.Hex(sha.Hash) != f.Sha256) problem = "sha256 не совпал";
                            }
                        }
                        catch (Exception ex)
                        {
                            if (firstNet == null) firstNet = ex;
                            log("download " + Host(sources[src]) + " " + f.Path + " attempt " + attempt + ": " + ex.Message);
                            try { File.Delete(dest); } catch { }
                            if (Is404(ex)) break;
                            if (attempt < 2) Thread.Sleep(RetryDelayMs);
                            continue;
                        }
                        if (problem == null) { ok = true; break; }
                        lastProblem = problem;
                        log("verify " + Host(sources[src]) + " " + f.Path + " attempt " + attempt + ": " + problem);
                        try { File.Delete(dest); } catch { }
                        if (attempt < 2) Thread.Sleep(RetryDelayMs);
                    }
                    if (ok) break;
                }
                if (!ok)
                {
                    if (lastProblem != null)
                        throw new SetupException("Файл «" + f.Path + "» скачался с ошибкой (" + lastProblem + "). Ничего не установлено, текущая версия не тронута. Возможно, репозиторий обновляется прямо сейчас — повтори через минуту.");
                    throw new SetupException(NetMessage(firstNet, f.Path) + " Ничего не установлено, текущая версия не тронута.", firstNet);
                }
                done = before + f.Size;
                progress(total > 0 ? (int)(done * 100 / total) : 100, label);
            }
            // версия внутри пакета должна совпадать с манифестом
            string vf = FsUtil.Combine(appNew, "version.txt");
            string pv = File.ReadAllText(vf, Encoding.UTF8).Trim();
            if (pv.Length > 0 && pv[0] == '﻿') pv = pv.Substring(1);
            if (pv != m.Version)
                throw new SetupException("Версия в файлах (" + Shorten(pv) + ") не совпадает со списком (" + m.Version + "). Репозиторий, похоже, обновляется — повтори через минуту. Ничего не установлено.");
        }

        static string Shorten(string s)
        {
            return s.Length > 20 ? s.Substring(0, 20) + "…" : s;
        }

        // ------------------------------------------------ шаг 2: подмена
        void MoveRetry(string from, string to)
        {
            System.Diagnostics.Stopwatch sw = System.Diagnostics.Stopwatch.StartNew();
            while (true)
            {
                try { DirMover(from, to); return; }
                catch (Exception ex)
                {
                    if (!FsUtil.IsTransientIo(ex) || sw.ElapsedMilliseconds >= BusyTimeoutMs) throw;
                    Thread.Sleep(100);
                }
            }
        }

        void DirSwap()
        {
            if (!Directory.Exists(appNew)) throw new SetupException("Подготовленная папка пропала: " + appNew);
            if (Directory.Exists(appOld)) FsUtil.SafeDeleteTree(appOld, null);
            bool movedOld = false;
            try
            {
                if (Directory.Exists(app)) { MoveRetry(app, appOld); movedOld = true; }
                MoveRetry(appNew, app);
            }
            catch (Exception ex)
            {
                if (movedOld && !Directory.Exists(app))
                {
                    try { DirMover(appOld, app); }
                    catch (Exception rb)
                    {
                        throw new SetupException("Установка не удалась (" + ex.Message + "), и откат тоже: предыдущая версия лежит в «" + appOld + "» — переименуй её обратно в «app».", rb);
                    }
                }
                throw;
            }
            try { FsUtil.SafeDeleteTree(appOld, null); } catch { }     // не критично: уберём при следующем запуске
        }

        void AssertNoReparseChain(string root, string dir)
        {
            string cur = FsUtil.NormPath(dir);
            string r = FsUtil.NormPath(root);
            while (cur.Length > r.Length && FsUtil.IsInside(cur, r))
            {
                if ((Directory.Exists(cur) || File.Exists(cur)) && FsUtil.IsReparsePoint(cur))
                    throw new SetupException("Внутри папки приложения есть ссылка «" + cur + "» — замена файлов отменена из соображений безопасности.");
                cur = Path.GetDirectoryName(cur);
            }
        }

        void CopyFilesInto(string from, string to, IList<string> rels)
        {
            foreach (string rel in rels)
            {
                string src = FsUtil.Combine(from, rel);
                string dest = FsUtil.Combine(to, rel);
                string dir = Path.GetDirectoryName(dest);
                AssertNoReparseChain(to, dir);
                Directory.CreateDirectory(dir);
                if (File.Exists(dest) && FsUtil.IsReparsePoint(dest))
                    throw new SetupException("Файл «" + dest + "» — ссылка; замена отменена из соображений безопасности.");
                string tmp = dest + "." + Guid.NewGuid().ToString("N").Substring(0, 8) + ".tmp";
                try
                {
                    File.Copy(src, tmp, true);
                    ReplaceRetry(tmp, dest);
                }
                finally { try { if (File.Exists(tmp)) File.Delete(tmp); } catch { } }
            }
        }

        void ReplaceRetry(string src, string dest)
        {
            System.Diagnostics.Stopwatch sw = System.Diagnostics.Stopwatch.StartNew();
            while (true)
            {
                try
                {
                    if (File.Exists(dest)) File.Replace(src, dest, null);
                    else File.Move(src, dest);
                    return;
                }
                catch (Exception ex)
                {
                    if (!FsUtil.IsTransientIo(ex) || sw.ElapsedMilliseconds >= BusyTimeoutMs) throw;
                    Thread.Sleep(100);
                }
            }
        }

        // папка app занята: старая версия копируется в app.old, потом каждый файл подменяется атомарно; всё проверяется, при сбое - откат из app.old
        void FileWiseSwap(Manifest m)
        {
            if (!Directory.Exists(app)) throw new SetupException("Папка приложения пропала: " + app);
            if (!Directory.Exists(appNew)) throw new SetupException("Подготовленная папка пропала: " + appNew);
            Dictionary<string, string> want = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            List<string> rels = new List<string>();
            foreach (ManifestFile f in m.Files)
            {
                want[f.Rel] = f.Sha256;
                rels.Add(f.Rel);
                if (!File.Exists(FsUtil.Combine(appNew, f.Rel))) throw new SetupException("Подготовленный файл пропал: " + f.Rel);
            }
            if (Directory.Exists(appOld)) FsUtil.SafeDeleteTree(appOld, null);
            List<string> oldRels = FsUtil.RelFiles(app);
            Directory.CreateDirectory(appOld);
            CopyFilesInto(app, appOld, oldRels);
            List<string> bad = new List<string>();
            try
            {
                CopyFilesInto(appNew, app, rels);
                foreach (string r in rels)
                {
                    string f = FsUtil.Combine(app, r);
                    if (!File.Exists(f) || FsUtil.Sha256File(f) != want[r]) bad.Add(r);
                }
            }
            catch (Exception ex) { bad.Add("(ошибка: " + ex.Message + ")"); }
            if (bad.Count > 0)
            {
                string rb = "предыдущая версия возвращена";
                try
                {
                    CopyFilesInto(appOld, app, oldRels);
                    HashSet<string> oldSet = new HashSet<string>(oldRels, StringComparer.OrdinalIgnoreCase);
                    foreach (string r in rels) if (!oldSet.Contains(r)) { try { File.Delete(FsUtil.Combine(app, r)); } catch { } }
                }
                catch (Exception ex) { rb = "ОТКАТ НЕ УДАЛСЯ (" + ex.Message + "): предыдущая версия лежит в «" + appOld + "»"; }
                throw new SetupException("Не удалось заменить файлы: " + string.Join(", ", bad.ToArray()) + " — " + rb + ". Закрой Glyphix и повтори.");
            }
            foreach (string r in oldRels) if (!want.ContainsKey(r)) { try { File.Delete(FsUtil.Combine(app, r)); } catch { } }
            try { FsUtil.SafeDeleteTree(appNew, null); } catch { }
            try { FsUtil.SafeDeleteTree(appOld, null); } catch { }
        }

        SwapKind Swap(Manifest m)
        {
            try
            {
                DirSwap();
                return SwapKind.DirectorySwap;
            }
            catch (Exception ex)
            {
                bool filewise = FsUtil.IsTransientIo(ex) && !(ex is SetupException) && Directory.Exists(app) && Directory.Exists(appNew);
                log("swap failed: " + ex.GetType().Name + ": " + ex.Message + " -> " + (filewise ? "filewise" : "abort"));
                if (!filewise) throw;
            }
            FileWiseSwap(m);
            return SwapKind.FileWise;
        }

        // ------------------------------------------------ всё вместе
        /// <summary>
        /// Манифест -> скачивание в app.new -> beforeSwap (UI закрывает Glyphix; false = отмена) -> подмена app.
        /// При любой ошибке app.new удаляется, текущая версия остаётся как была.
        /// progress: 0..100 для скачивания; затем 100 с текстом о следующем шаге.
        /// </summary>
        public InstallResult Run(Action<int, string> progress, Func<Manifest, bool> beforeSwap)
        {
            if (progress == null) progress = delegate (int p, string t) { };
            try { Directory.CreateDirectory(home); }
            catch (Exception ex) { throw new SetupException("Не удалось создать папку «" + home + "»: " + ex.Message, ex); }
            CheckLayout();
            try { RepairLeftovers(); }
            catch (Exception ex) { throw new SetupException("Не удалось убрать остатки прошлой установки: " + ex.Message, ex); }
            progress(0, "Проверяю последнюю версию…");
            Manifest m = FetchManifest();
            try
            {
                Stage(m, progress);
                if (beforeSwap != null && !beforeSwap(m)) throw new SetupCancelledException();
                progress(100, "Устанавливаю…");
                SwapKind kind = Swap(m);
                InstallResult r = new InstallResult();
                r.Version = m.Version; r.FileCount = m.Files.Count; r.TotalSize = m.TotalSize; r.Swap = kind;
                return r;
            }
            catch
            {
                try { if (Directory.Exists(appNew)) FsUtil.SafeDeleteTree(appNew, null); } catch { }
                throw;
            }
        }
    }
}
