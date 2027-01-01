using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace OpenCruise.BuildManager;

public sealed record UsbVolume(string Letter, string Fs, string Label, long Size, long Free);
public sealed record UsbDisk(int Number, string Name, string Id, long Size, List<UsbVolume> Volumes);

/// <summary>
/// USB メモリ。更新用は opencruise-update フォルダへ写すだけ(中身は消さない)。
/// インストーラー用は FAT32 の直下に置く。FAT32 でないときだけ、確認を取ってからディスクごとフォーマットする(管理者の確認が出る)。
/// </summary>
public static class Usb
{
    /// <summary>これより大きいものはフォーマットしない(外付けのハードディスクをまちがえて消さないように)。</summary>
    public const long MaxFormat = 260_000_000_000;

    /// <summary>試験用(Linux): このフォルダの中のフォルダを、USB メモリのかわりに使う。</summary>
    private static readonly string? Fake = Environment.GetEnvironmentVariable("OPENCRUISE_BUILD_FAKE_USB");

    private const string ListScript = """
        $ErrorActionPreference = 'Stop'
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        $list = New-Object System.Collections.ArrayList
        foreach ($d in @(Get-Disk | Where-Object { @('USB','SD','MMC') -contains [string]$_.BusType -and -not $_.IsBoot -and -not $_.IsSystem -and $_.Size -gt 0 })) {
            $volumes = New-Object System.Collections.ArrayList
            foreach ($p in @(Get-Partition -DiskNumber $d.Number -ErrorAction SilentlyContinue)) {
                if (-not $p.DriveLetter -or [int][char]$p.DriveLetter -lt 65) { continue }
                $v = Get-Volume -DriveLetter $p.DriveLetter -ErrorAction SilentlyContinue
                if ($v) { [void]$volumes.Add(@{ letter = [string]$p.DriveLetter; fs = [string]$v.FileSystem; label = [string]$v.FileSystemLabel; size = [int64]$v.Size; free = [int64]$v.SizeRemaining }) }
            }
            [void]$list.Add(@{ number = [int]$d.Number; name = ([string]$d.FriendlyName).Trim(); id = [string]$d.UniqueId; size = [int64]$d.Size; volumes = $volumes })
        }
        ConvertTo-Json -InputObject $list -Depth 5 -Compress
        """;

    public static async Task<List<UsbDisk>> ListAsync(string saveDir)
    {
        List<UsbDisk> disks;
        if (Fake is not null)
            disks = [.. Directory.GetDirectories(Fake).Order().Select((d, i) => new UsbDisk(i + 1, Path.GetFileName(d), "fake-" + i, 32_000_000_000,
                [new UsbVolume(d, File.Exists(Path.Combine(d, ".fs")) ? File.ReadAllText(Path.Combine(d, ".fs")).Trim() : "FAT32", "", 32_000_000_000, 20_000_000_000)]))];
        else
        {
            var text = await PowerShellAsync(ListScript) ?? throw new Problem("USB メモリの一覧を読めませんでした(PowerShell の Get-Disk が使えません)");
            disks = JsonSerializer.Deserialize<List<UsbDisk>>(text, AppSettings.Json) ?? [];
        }
        // 保存先に使っているディスクは出さない
        var save = saveDir.Length > 1 && saveDir[1] == ':' ? saveDir[..1].ToUpperInvariant() : "?";
        return [.. disks.Where(d => !d.Volumes.Any(v => v.Letter.Equals(save, StringComparison.OrdinalIgnoreCase)))];
    }

    private static string Root(UsbVolume v) => Fake is not null ? v.Letter : v.Letter + @":\";

    /// <summary>更新用の USB に残っている、前の更新ファイル(作るときに消す)。</summary>
    public static List<string> OldUpdates(UsbVolume v)
    {
        var folder = Path.Combine(Root(v), "opencruise-update");
        try
        {
            return Directory.Exists(folder)
                ? [.. Directory.GetFiles(folder).Where(f => Path.GetFileName(f) is var n && n.StartsWith("opencruise-", StringComparison.Ordinal)
                    && (n.EndsWith(".ocapp", StringComparison.Ordinal) || n.EndsWith(".raucb", StringComparison.Ordinal)))] : [];
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return []; }
    }

    public static async Task WriteUpdateAsync(Jobs job, Item item, UsbVolume v, CancellationToken stop)
    {
        var folder = Directory.CreateDirectory(Path.Combine(Root(v), "opencruise-update")).FullName;
        var target = Path.Combine(folder, Path.GetFileName(item.Path));
        CheckRoom(v, item.Size, item.Size);
        foreach (var old in OldUpdates(v)) { job.Log("前の更新ファイルを消します: " + Path.GetFileName(old)); File.Delete(old); }
        long done = 0;
        var sum = await Library.CopyAsync(item.Path, target + ".copying", n => job.Progress(done += n, item.Size, Path.GetFileName(target)), stop);
        if (item.Sha256 != "" && sum != item.Sha256) { File.Delete(target + ".copying"); throw new Problem("保存したファイルが壊れています。作り直してください"); }
        File.Move(target + ".copying", target, overwrite: true);
    }

    public static async Task WriteInstallerAsync(Jobs job, Item item, UsbVolume v, CancellationToken stop)
    {
        if (!v.Fs.Equals("FAT32", StringComparison.OrdinalIgnoreCase)) throw new Problem("インストーラーの USB は FAT32 でないと起動できません");
        CheckRoom(v, item.Size, Directory.EnumerateFiles(item.Path, "*", SearchOption.AllDirectories).Max(f => new FileInfo(f).Length));
        // 前に作ったインストーラーの OS のイメージ(大きい)は消す。ほかのファイルには触らない
        var images = Path.Combine(Root(v), "opencruise-os");
        if (Directory.Exists(images))
            foreach (var old in Directory.GetFiles(images, "opencruise-os-*.wic.zst")) { job.Log("前のイメージを消します: " + Path.GetFileName(old)); File.Delete(old); }
        long done = 0;
        await Library.CopyTreeAsync(item.Path, Root(v), n => job.Progress(done += n, item.Size), stop);
    }

    private static void CheckRoom(UsbVolume v, long need, long largest)
    {
        if (v.Free < need + (64 << 20)) throw new Problem($"USB メモリの空きが足りません(要る {need / 1_000_000} MB、空き {v.Free / 1_000_000} MB)");
        if (v.Fs.StartsWith("FAT", StringComparison.OrdinalIgnoreCase) && largest >= uint.MaxValue) throw new Problem("FAT32 には 4 GB を超えるファイルを入れられません。exFAT の USB メモリを使ってください");
    }

    /// <summary>ディスクごと消して FAT32 にする。選んだときと同じディスクかを、管理者の側でもう一度確かめる。</summary>
    public static async Task<UsbVolume> FormatAsync(Jobs job, UsbDisk disk, string saveDir)
    {
        if (disk.Size > MaxFormat) throw new Problem("260 GB より大きいディスクは、まちがいを防ぐためフォーマットしません。もっと小さい USB メモリを使ってください");
        if (Fake is not null)
        {
            File.WriteAllText(Path.Combine(disk.Volumes[0].Letter, ".fs"), "FAT32");
            return (await ListAsync(saveDir)).First(d => d.Id == disk.Id).Volumes[0];
        }
        // Windows が作れる FAT32 は 32 GB まで
        var size = disk.Size > 31_000_000_000 ? " size=29000" : "";
        var script = $$"""
            $d = Get-Disk -Number {{disk.Number}}
            if (@('USB','SD','MMC') -notcontains [string]$d.BusType -or $d.IsBoot -or $d.IsSystem -or [int64]$d.Size -ne {{disk.Size}} -or [string]$d.UniqueId -ne '{{disk.Id.Replace("'", "''")}}') { exit 10 }
            $f = [IO.Path]::GetTempFileName()
            Set-Content -Path $f -Encoding Ascii -Value @('select disk {{disk.Number}}', 'clean', 'convert mbr noerr', 'create partition primary{{size}}', 'format fs=fat32 label=OPENCRUISE quick', 'assign noerr')
            diskpart /s $f | Out-Null
            $code = $LASTEXITCODE
            Remove-Item $f
            if ($code -ne 0) { exit 11 }
            exit 0
            """;
        var info = new ProcessStartInfo("powershell.exe") { UseShellExecute = true, Verb = "runas", WindowStyle = ProcessWindowStyle.Hidden, Arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand " + Encode(script) };
        try
        {
            using var p = Process.Start(info)!;
            await p.WaitForExitAsync();
            if (p.ExitCode == 10) throw new Problem("選んだ USB メモリと違うものがつながっています。もう一度選んでください(何も消していません)");
            if (p.ExitCode != 0) throw new Problem($"フォーマットに失敗しました({p.ExitCode})。USB メモリを使っているほかの窓を閉じて、やり直してください");
        }
        catch (System.ComponentModel.Win32Exception) { throw new Problem("管理者の確認で「いいえ」が選ばれたので、やめました(何も消していません)"); }
        job.Log("FAT32 にしました。Windows が見つけるのを待っています");
        for (var i = 0; i < 20; i++)
        {
            await Task.Delay(1000);
            if ((await ListAsync(saveDir)).Find(d => d.Number == disk.Number && d.Size == disk.Size)?.Volumes.Find(v => v.Fs == "FAT32") is { } volume) return volume;
        }
        throw new Problem("フォーマットはできましたが、ドライブ文字が付きません。USB メモリを挿し直して、もう一度作ってください");
    }

    /// <summary>取り外せる状態にする(できなくても、書き込みは終わっている)。</summary>
    public static async Task<bool> EjectAsync(UsbVolume v)
    {
        if (Fake is not null) return true;
        await PowerShellAsync($"(New-Object -ComObject Shell.Application).NameSpace(17).ParseName('{v.Letter}:').InvokeVerb('Eject'); Start-Sleep -Seconds 3");
        return !new DriveInfo(v.Letter).IsReady;
    }

    private static string Encode(string script) => Convert.ToBase64String(Encoding.Unicode.GetBytes(script));

    private static Task<string?> PowerShellAsync(string script) => Wsl.CaptureAsync(new ProcessStartInfo("powershell.exe")
    {
        CreateNoWindow = true, UseShellExecute = false, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
        StandardOutputEncoding = new UTF8Encoding(false),
        Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + Encode(script),
    });
}
