#Requires -Version 5.1
<#
    IDM Clean About
    ---------------------------------------------------------------------------
    Opens IDM's own About dialog and replaces its "Check for Update" button with
    one that runs IDM Clean Activate.

    This never modifies IDMan.exe. It only:
      * opens the real About window (Help -> About, command 32786),
      * hides the native button (control 1161) while the window is open,
      * places a standard button in the same rectangle,
      * restores the native button when the window closes.

    No background process, no scheduled task, no network access.
#>
[CmdletBinding()]
param(
    [switch]$Test
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$WorkDir = Join-Path $env:LOCALAPPDATA 'IDM_Clean'
if (-not (Test-Path -LiteralPath $WorkDir)) {
    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
}
$LogFile = Join-Path $WorkDir 'about.log'

function Write-AboutLog {
    param([string]$Text)
    try {
        Add-Content -LiteralPath $LogFile -Encoding UTF8 -Value (
            (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) +
            '  ' + $Text)
    }
    catch { $null = $_ }
}

function Show-AboutError {
    param([string]$Text)
    Write-AboutLog ('ERROR: ' + $Text)
    [void][System.Windows.Forms.MessageBox]::Show(
        $Text + [Environment]::NewLine + [Environment]::NewLine + 'Log: ' + $LogFile,
        'IDM Clean About',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error)
}

$code = @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class AboutButton
{
    public delegate bool EnumProc(IntPtr h, IntPtr p);
    public delegate IntPtr WndProcDelegate(IntPtr h, uint msg, IntPtr w, IntPtr l);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc cb, IntPtr p);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr p);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] private static extern IntPtr GetDlgItem(IntPtr h, int id);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] private static extern int MapWindowPoints(IntPtr from, IntPtr to, ref RECT r, uint n);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateWindowEx(uint ex, string cls, string text, uint style,
        int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll")] private static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool DestroyWindow(IntPtr h);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr h, IntPtr after,
        int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW", SetLastError = true)]
    private static extern IntPtr SetWindowLongPtr64(IntPtr h, int idx, IntPtr val);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW", SetLastError = true)]
    private static extern int SetWindowLong32(IntPtr h, int idx, int val);
    [DllImport("user32.dll")] private static extern IntPtr CallWindowProc(IntPtr prev, IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr GetModuleHandle(string name);
    [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] private static extern int SetWindowTheme(IntPtr h, string app, string idList);
    [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr h);

    private const int GWLP_WNDPROC = -4;
    private const uint WM_LBUTTONDOWN = 0x0201;
    private const uint WM_LBUTTONUP = 0x0202;
    private const uint WM_LBUTTONDBLCLK = 0x0203;
    private const uint WM_KEYDOWN = 0x0100;
    private const uint WM_KEYUP = 0x0101;
    private const uint WM_SETFONT = 0x0030;
    private const uint WM_CAPTURECHANGED = 0x0215;
    private const uint BM_SETSTATE = 0x00F3;
    private const uint WS_CHILD = 0x40000000;
    private const uint WS_VISIBLE = 0x10000000;
    private const uint WS_TABSTOP = 0x00010000;
    private const uint BS_PUSHBUTTON = 0x00000000;
    private const uint SWP_NOSIZE = 0x0001;
    private const uint SWP_NOZORDER = 0x0004;
    private const uint SWP_NOACTIVATE = 0x0010;

    public static bool Clicked = false;
    public static int LastError = 0;
    private static IntPtr _button = IntPtr.Zero;
    private static IntPtr _native = IntPtr.Zero;
    private static IntPtr _oldProc = IntPtr.Zero;
    private static WndProcDelegate _proc;

    public static List<IntPtr> FindAboutWindows(uint pid)
    {
        List<IntPtr> list = new List<IntPtr>();
        EnumWindows(delegate(IntPtr h, IntPtr p)
        {
            uint wp;
            GetWindowThreadProcessId(h, out wp);
            if (wp != pid) return true;
            if (!IsWindowVisible(h)) return true;
            StringBuilder cls = new StringBuilder(64);
            GetClassName(h, cls, cls.Capacity);
            if (cls.ToString() != "#32770") return true;
            StringBuilder txt = new StringBuilder(512);
            GetWindowText(h, txt, txt.Capacity);
            if (txt.ToString().IndexOf("About Internet Download Manager", StringComparison.OrdinalIgnoreCase) >= 0)
                list.Add(h);
            return true;
        }, IntPtr.Zero);
        return list;
    }

    public static IntPtr FindMainWindow(uint pid)
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr h, IntPtr p)
        {
            uint wp;
            GetWindowThreadProcessId(h, out wp);
            if (wp != pid) return true;
            StringBuilder cls = new StringBuilder(64);
            GetClassName(h, cls, cls.Capacity);
            if (cls.ToString() != "#32770") return true;
            StringBuilder txt = new StringBuilder(512);
            GetWindowText(h, txt, txt.Capacity);
            string t = txt.ToString();
            if (t.StartsWith("Internet Download Manager", StringComparison.OrdinalIgnoreCase))
            {
                found = h;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static IntPtr FindUpdateButton(IntPtr about)
    {
        IntPtr b = GetDlgItem(about, 1161);
        if (b != IntPtr.Zero) return b;
        IntPtr found = IntPtr.Zero;
        EnumChildWindows(about, delegate(IntPtr h, IntPtr p)
        {
            StringBuilder cls = new StringBuilder(64);
            GetClassName(h, cls, cls.Capacity);
            if (cls.ToString() != "Button") return true;
            StringBuilder txt = new StringBuilder(256);
            GetWindowText(h, txt, txt.Capacity);
            if (txt.ToString().IndexOf("Update", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                found = h;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static bool Attach(IntPtr about, IntPtr native, string text, IntPtr font)
    {
        if (about == IntPtr.Zero || native == IntPtr.Zero) return false;
        Detach();
        Clicked = false;
        _native = native;

        RECT r;
        if (!GetWindowRect(native, out r)) return false;
        RECT p = r;
        MapWindowPoints(IntPtr.Zero, about, ref p, 2);
        int w = r.Right - r.Left;
        int h = r.Bottom - r.Top;
        if (w <= 0 || h <= 0) return false;

        _proc = new WndProcDelegate(WndProcImpl);
        ShowWindow(native, 0);
        _button = CreateWindowEx(0, "Button", text,
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_PUSHBUTTON,
            p.Left, p.Top, w, h, about, (IntPtr)40000, GetModuleHandle(null), IntPtr.Zero);
        LastError = Marshal.GetLastWin32Error();
        if (_button == IntPtr.Zero)
        {
            ShowWindow(native, 5);
            return false;
        }

        IntPtr old;
        if (IntPtr.Size == 8)
            old = SetWindowLongPtr64(_button, GWLP_WNDPROC, Marshal.GetFunctionPointerForDelegate(_proc));
        else
            old = (IntPtr)SetWindowLong32(_button, GWLP_WNDPROC, Marshal.GetFunctionPointerForDelegate(_proc).ToInt32());
        _oldProc = old;

        if (font != IntPtr.Zero) SendMessage(_button, WM_SETFONT, font, (IntPtr)1);
        try { SetWindowTheme(_button, "Explorer", null); } catch { }

        RECT rb, rn;
        if (GetWindowRect(_button, out rb) && GetWindowRect(native, out rn))
        {
            int dx = rn.Left - rb.Left;
            int dy = rn.Top - rb.Top;
            if (dx != 0 || dy != 0)
                SetWindowPos(_button, IntPtr.Zero, p.Left + dx, p.Top + dy, 0, 0,
                    SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        }
        return true;
    }

    public static void Detach()
    {
        if (_button != IntPtr.Zero && IsWindow(_button)) DestroyWindow(_button);
        _button = IntPtr.Zero;
        if (_native != IntPtr.Zero && IsWindow(_native)) ShowWindow(_native, 5);
        _native = IntPtr.Zero;
        _oldProc = IntPtr.Zero;
    }

    public static bool IsAttached { get { return _button != IntPtr.Zero && IsWindow(_button); } }
    public static IntPtr ButtonHandle { get { return _button; } }

    private static IntPtr WndProcImpl(IntPtr h, uint msg, IntPtr w, IntPtr l)
    {
        if (msg == WM_LBUTTONDOWN || msg == WM_LBUTTONDBLCLK)
        {
            SendMessage(h, BM_SETSTATE, (IntPtr)1, IntPtr.Zero);
            return IntPtr.Zero;
        }
        if (msg == WM_LBUTTONUP)
        {
            SendMessage(h, BM_SETSTATE, IntPtr.Zero, IntPtr.Zero);
            Clicked = true;
            return IntPtr.Zero;
        }
        if (msg == WM_KEYDOWN && w == (IntPtr)0x20)
        {
            SendMessage(h, BM_SETSTATE, (IntPtr)1, IntPtr.Zero);
            return IntPtr.Zero;
        }
        if (msg == WM_KEYUP && w == (IntPtr)0x20)
        {
            SendMessage(h, BM_SETSTATE, IntPtr.Zero, IntPtr.Zero);
            Clicked = true;
            return IntPtr.Zero;
        }
        if (msg == WM_KEYDOWN && w == (IntPtr)0x0D)
        {
            SendMessage(h, BM_SETSTATE, (IntPtr)1, IntPtr.Zero);
            Clicked = true;
            return IntPtr.Zero;
        }
        if (msg == WM_KEYUP && w == (IntPtr)0x0D)
        {
            SendMessage(h, BM_SETSTATE, IntPtr.Zero, IntPtr.Zero);
            return IntPtr.Zero;
        }
        if (msg == WM_CAPTURECHANGED)
        {
            SendMessage(h, BM_SETSTATE, IntPtr.Zero, IntPtr.Zero);
            return IntPtr.Zero;
        }
        return CallWindowProc(_oldProc, h, msg, w, l);
    }
}
'@

Add-Type -TypeDefinition $code -Language CSharp

function Get-IdmExe {
    try {
        $key = Get-ItemProperty -LiteralPath 'HKCU:\Software\DownloadManager' -Name 'ExePath' -ErrorAction Stop
        if ($key.ExePath -and (Test-Path -LiteralPath $key.ExePath)) { return [string]$key.ExePath }
    }
    catch { $null = $_ }
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Internet Download Manager\IDMan.exe')
        (Join-Path $env:ProgramFiles 'Internet Download Manager\IDMan.exe')
    )
    foreach ($p in $candidates) {
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    return $null
}

function Wait-ForWindow {
    param([System.Diagnostics.Process]$Process, [int]$Seconds = 10)
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        $Process.Refresh()
        if ($Process.MainWindowHandle -ne 0) { return $Process.MainWindowHandle }
        Start-Sleep -Milliseconds 250
    }
    return [IntPtr]::Zero
}

$font = $null
$hFont = [IntPtr]::Zero
$about = [IntPtr]::Zero
$native = [IntPtr]::Zero
$attached = $false
$launch = $false
$script:AboutFailed = $false
$mutex = $null
$haveMutex = $false

try {
    $mutex = New-Object System.Threading.Mutex($false, 'Local\IDM_Clean_About')
    $haveMutex = $mutex.WaitOne(0)
}
catch [System.Threading.AbandonedMutexException] {
    $haveMutex = $true
}
catch {
    $haveMutex = $true
}
if (-not $haveMutex) {
    [void][System.Windows.Forms.MessageBox]::Show(
        'IDM Clean About is already running.' + [Environment]::NewLine + [Environment]::NewLine +
        'Finish or close the open About window first.',
        'IDM Clean About',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Information)
    exit 0
}

try {
    Write-AboutLog 'start'

    $idm = @(Get-Process -Name 'IDMan' -ErrorAction SilentlyContinue) | Select-Object -First 1
    if (-not $idm) {
        $exe = Get-IdmExe
        if (-not $exe) { throw 'Internet Download Manager was not found.' }
        Write-AboutLog ('starting IDM: ' + $exe)
        Start-Process -FilePath $exe | Out-Null
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Milliseconds 250
            $idm = @(Get-Process -Name 'IDMan' -ErrorAction SilentlyContinue) | Select-Object -First 1
            if ($idm) { break }
        }
        if (-not $idm) { throw 'IDM did not start.' }
    }

    $pidValue = [uint32]$idm.Id
    $main = Wait-ForWindow -Process $idm -Seconds 10
    if ($main -eq [IntPtr]::Zero) { $main = [AboutButton]::FindMainWindow($pidValue) }
    if ($main -eq [IntPtr]::Zero) { throw 'The IDM main window was not found.' }

    $abouts = [AboutButton]::FindAboutWindows($pidValue)
    if ($abouts.Count -eq 0) {
        Write-AboutLog 'opening About (32786)'
        [void][AboutButton]::PostMessage($main, 0x0111, [IntPtr]32786, [IntPtr]::Zero)
        for ($i = 0; $i -lt 24; $i++) {
            Start-Sleep -Milliseconds 250
            $abouts = [AboutButton]::FindAboutWindows($pidValue)
            if ($abouts.Count -gt 0) { break }
        }
    }
    if ($abouts.Count -eq 0) { throw 'IDM did not open its About window.' }

    $about = $abouts[0]
    [void][AboutButton]::BringWindowToTop($about)
    [void][AboutButton]::SetForegroundWindow($about)
    $native = [AboutButton]::FindUpdateButton($about)
    if ($native -eq [IntPtr]::Zero) { throw 'The Check for Update button was not found in the About window.' }

    $font = New-Object System.Drawing.Font('Tahoma', 8)
    $hFont = $font.ToHfont()

    if (-not [AboutButton]::Attach($about, $native, 'Check for Updates', $hFont)) {
        $le = [AboutButton]::LastError
        throw ('The replacement button could not be created (Win32 error ' + $le + ').')
    }
    $attached = $true
    Write-AboutLog ('attached: about=' + $about + ' native=' + $native + ' button=' + [AboutButton]::ButtonHandle)

    $deadline = (Get-Date).AddMinutes(15)
    while ((Get-Date) -lt $deadline -and [AboutButton]::IsWindow($about)) {
        [System.Windows.Forms.Application]::DoEvents()
        if ([AboutButton]::Clicked) { break }
        Start-Sleep -Milliseconds 50
    }

    if ([AboutButton]::Clicked) {
        Write-AboutLog 'button clicked'
        $launch = $true
    }
    else {
        Write-AboutLog 'window closed or timed out'
    }
}
catch {
    $script:AboutFailed = $true
    Show-AboutError $_.Exception.Message
}
finally {
    if ($attached) { [AboutButton]::Detach() }
    if ($hFont -ne [IntPtr]::Zero) { [void][AboutButton]::DeleteObject($hFont) }
    if ($font) { $font.Dispose() }

    if ($launch) {
        try {
            if ([AboutButton]::IsWindow($about)) {
                [void][AboutButton]::PostMessage($about, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
            }
            Start-Sleep -Milliseconds 400
            if ($Test) {
                Write-AboutLog 'TEST: would start the activator now'
            }
            else {
                $cmd = Join-Path $PSScriptRoot 'IDM_Clean_Activate.cmd'
                $ps1 = Join-Path $PSScriptRoot 'IDM_Clean_Activate.ps1'
                if (Test-Path -LiteralPath $cmd) {
                    Write-AboutLog ('launching ' + $cmd)
                    Start-Process -FilePath $cmd | Out-Null
                }
                elseif (Test-Path -LiteralPath $ps1) {
                    Write-AboutLog ('launching ' + $ps1)
                    Start-Process -FilePath 'powershell.exe' -ArgumentList @(
                        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $ps1 + '"')
                    ) | Out-Null
                }
                else {
                    throw 'IDM_Clean_Activate.cmd was not found next to IDM_Clean_About.ps1.'
                }
            }
        }
        catch {
            $script:AboutFailed = $true
            Show-AboutError $_.Exception.Message
        }
    }

    if ($haveMutex -and $mutex) {
        try { $mutex.ReleaseMutex() } catch { $null = $_ }
    }
    if ($mutex) { $mutex.Dispose() }
}

if ($script:AboutFailed) { exit 1 }
exit 0
