"""Run with python tests/test_hooks.py [directory containing gifsicle.exe and gifdiff.exe]."""
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
tools = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "gifsicle"

with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    for name in ("gif_opt_losless.ps1", "Core-Optimizer.ps1"):
        shutil.copyfile(root / name, work / name)
    (work / "gifsicle").mkdir()
    for name in ("gifsicle.exe", "gifdiff.exe"):
        shutil.copyfile(tools / name, work / "gifsicle" / name)
    src = work / "input files"
    src.mkdir()
    # One pixel and a 256-color palette with 254 unused entries.
    gif = (bytes.fromhex("47494638396101000100870000000000ffffff") + bytes(254 * 3)
           + bytes.fromhex("2c00000000010001000002024401003b"))
    original = src / "sample.gif"
    original.write_bytes(gif)
    (work / "prepare.ps1").write_text("""
        param($Path, $Mode)
        Add-Content -LiteralPath "$PSScriptRoot/calls.txt" -Value $Mode
        if ($Mode -eq 'skip file') {
            [IO.File]::WriteAllText($Path, 'modified copy')
            return $false
        }
        return $true
    """)
    (work / "reject.ps1").write_text("""
        param($Source, $Candidate)
        if (!(Test-Path -LiteralPath $Source) -or !(Test-Path -LiteralPath $Candidate)) {
            throw 'Missing path'
        }
        Add-Content -LiteralPath "$PSScriptRoot/calls.txt" -Value 'reject'
        return $false
    """)
    subprocess.run(["pwsh", "-NoProfile", "-Command", """
        $ErrorActionPreference = 'Stop'
        $src = Join-Path $PWD 'input files'
        ./gif_opt_losless.ps1 $src (Join-Path $PWD 'gif') -j 1 -VerboseOutput
        $params = @{
            InputPath = $src
            ToolPath = Join-Path $PWD 'gifsicle/gifsicle.exe'
            Extensions = '*.gif'
            ThrottleLimit = 1
            ArgumentSets = @('-O1 {src} -o {dest}', '-O3 {src} -o {dest}')
            VerboseOutput = $true
        }
        $pre = Join-Path $PWD 'prepare.ps1'
        $val = Join-Path $PWD 'reject.ps1'
        ./Core-Optimizer.ps1 @params -PreProcessorPath $pre -PreProcessorArgs '{src} "skip file"' -InPlace -ValidatorPath $val
        ./Core-Optimizer.ps1 @params -PreProcessorPath $pre -PreProcessorArgs '{src} run' -InPlace -ValidatorPath $val
        ./Core-Optimizer.ps1 @params -PreProcessorPath (Join-Path $PWD 'gifsicle/gifdiff.exe') -PreProcessorArgs '{src} {src}' -OutputPath (Join-Path $PWD 'exe')
    """], cwd=work, check=True)
    assert original.read_bytes() == gif
    assert (work / "calls.txt").read_text().splitlines() == ["skip file", "run", "reject", "reject"]
    for folder in ("gif", "exe"):
        output = work / folder / original.name
        assert 0 < output.stat().st_size < len(gif)
        subprocess.run([tools / "gifdiff.exe", original, output], check=True)
    print("Hook and GIF tests passed")
