# PowerShell Image Optimization Suite

A collection of PowerShell scripts for batch image optimization using industry-standard tools (**oxipng**, **MozJPEG**, and **Gifsicle**). These scripts automate the process of finding the best compression parameters to reduce file size without compromising quality.

## 🛠 Prerequisites & Installation

**Important:** These scripts now require **PowerShell 7.0 or higher**. They utilize `ForEach-Object -Parallel` for high-performance concurrent processing.

To use these scripts, you must download the required binaries and place them in specific subdirectories within the script folder.

1. **MozJPEG:** [Download from GitHub](https://github.com/garyzyg/mozjpeg-windows/releases)
2. **oxipng:** [Download from GitHub](https://github.com/oxipng/oxipng/releases)
3. **Gifsicle:** [Download from eternallybored.org](https://eternallybored.org/misc/gifsicle/)
4. **ECT (Efficient Compression Tool):** [Download from GitHub](https://github.com/fhanau/Efficient-Compression-Tool/releases)
5. **libwebp:** [Download cwebp](https://developers.google.com/speed/webp/download)

**Required Directory Structure:**

```text
/ProjectRoot
│   ├── mozjpeg/
│   │   ├── cjpeg-static.exe
│   │   └── jpegtran-static.exe
│   ├── oxipng/
│   │   └── oxipng.exe
│   ├── gifsicle/
│   │   ├── gifsicle.exe
│   │   └── gifdiff.exe
│   ├── ect/
│   │   └── ect.exe
│   ├── webp/
│   │   └── cwebp.exe
│   ├── webp_opt_lossless.ps1
│   ├── Test-WebPLossless.ps1
│   ├── Preprocess-Zip.ps1
│   ├── Validate-Zip.ps1
│   ├── Zip-Headers.ps1
│   ├── jpg_opt.ps1
│   ├── png_opt.ps1
│   └── ... (other scripts)
```

## 🚀 Usage

Run the scripts via PowerShell 7 (`pwsh`). You can specify an output directory or omit it to optimize files in place (requires confirmation).

**Syntax:**

```powershell
.\<Script_Name.ps1> -InputPath "<Path>" [-OutputPath "<Path>"] [-j <Threads>] [-AsciiTempMode]
```

**Parameters:**

* `-InputPath`: The folder containing images to optimize (Recursive).
* `-OutputPath`: (Optional) Where to save optimized files. If omitted, it prompts to replace originals.
* `-j`: (Optional) Number of parallel threads. Defaults to the number of CPU cores.
* `-AsciiTempMode`: (Optional) A compatibility switch. If enabled, files are copied to a temporary directory with ASCII-only filenames before processing. Use this if the underlying tools (like MozJPEG) struggle with Unicode/Special characters in file paths. Enabled by default in ECT scripts.
* `-VerboseOutput`: (Optional) Enables detailed legacy console output, printing individual file compression stats (original size, compressed size, percentage, processing time) as each file completes.
* `-InPlace`: (Optional) Replaces the original files immediately during the optimization process without asking for confirmation at the end. Ignored if `-OutputPath` is specified.

**Example:**

```powershell
.\jpg_opt.ps1 "C:\Photos\Input" -j 4 -AsciiTempMode
```

## 📊 Output & Logging

By default, the optimization process uses a compact output mode inspired by oxipng:

* **Real-time Progress Counter**: A dynamic counter (`Files processed: X/Y`) updates in place on a single console line during execution.
* **Overall Summary**: Upon completion, an aggregate summary is printed containing:
  * Total **Input size** and **Output size**.
  * **Total saved** bytes and percentage savings.
  * Number of files that could not be optimized further.
* **Adaptive Unit Display**: File sizes are automatically formatted into human-readable units (`KiB`, `MiB`, `GiB`) depending on the total volume processed.

If you need to inspect individual file results during processing, pass the `-VerboseOutput` parameter to restore detailed per-file logging.

## 📜 Script Descriptions

All scripts utilize parallel processing via `Core-Optimizer.ps1`.

| Script Name | Target | Description |
| --- | --- | --- |
| **`jpg_opt.ps1`** | JPG, PNG, BMP, etc. | **Brute-force.** Tests 21 MozJPEG parameter combinations per file and selects the smallest. Converts non-JPG inputs to JPG. |
| **`jpg_opt_losless.ps1`** | JPG | **Lossless.** Uses `jpegtran` to optimize Huffman tables and strip metadata. |
| **`png_opt.ps1`** | PNG, APNG | **Standard.** Uses `oxipng` with `max` optimization and safe metadata stripping. |
| **`png_opt_slow.ps1`** | PNG, APNG | **Max Compression.** Uses `oxipng` with the **Zopfli** algorithm. Much slower, but produces the smallest possible PNGs. |
| **`png_opt_not_safe.ps1`** | PNG, APNG | **Aggressive.** Removes all metadata/chunks and uses aggressive alpha handling. |
| **`png_opt_slow_not_safe.ps1`** | PNG, APNG | **Ultra Aggressive.** Combines Zopfli compression with "not safe" metadata/alpha stripping. |
| **`ect_png_strict.ps1`** | PNG, APNG | **ECT Strict Lossless.** Uses ECT (`-9 --reuse`). Keeps original PNG filter and colortype intact. Works faster than `png_opt_slow.ps1`, with compression efficiency varying depending on the file (sometimes better, sometimes worse). |
| **`ect_png_opt.ps1`** | PNG, APNG | **ECT Full Optimization.** Uses ECT (`-9`). Allows modification of filter and colortype. Typically yields better compression ratios than `png_opt_slow.ps1`, but color type and internal structure may be altered. |
| **`ect_zip_opt.ps1`** | ZIP | **ZIP Archive.** Converts Unicode Path fields to UTF-8 filenames before running ECT (`-9 -zip --disable-png --disable-jpg`). Checks filenames, sizes and CRCs before accepting a smaller archive. |
| **`ect_gzip_opt.ps1`** | GZ, GZIP, TGZ, SVGZ | **GZIP Archive.** Uses ECT (`-9 -gzip --disable-png --disable-jpg`) to optimize GZIP-compressed files. |
| **`gif_opt_losless.ps1`** | GIF | **Lossless.** Uses `gifsicle` (O3) and verifies integrity using `gifdiff` to ensure frames remain identical. |
| **`webp_opt_lossless.ps1`** | WebP | Recompresses static lossless WebP with `cwebp -lossless -q 100 -m 6`. Skips lossy and animated images. Use `-Exact` to preserve RGB values of fully transparent pixels. cwebp drops EXIF, ICC and XMP metadata. |

## Optional processing steps in Core-Optimizer.ps1

* `-PreProcessorPath` runs once per file on a temporary copy before any optimizer runs. `-PreProcessorArgs` defaults to `{src}`. A failed check skips that file. All argument sets use the prepared copy.
* `-ValidatorPath` checks a candidate before it can become the best result. `-ValidatorArgs` defaults to `{src} {dest}`, representing the prepared input and candidate. A failed check rejects the candidate. The original size remains the threshold for saving a result.
* Both paths accept an executable (exit code zero means success) or a PowerShell script running in the worker process. Scripts receive positional arguments and must return exactly one Boolean. Use double quotes around literal arguments containing spaces. Throw an exception to stop processing the file with a diagnostic visible under `-VerboseOutput`.

## ⚠️ Important Notes

* **ZIP filenames.** Keep the three ZIP helper scripts beside `ect_zip_opt.ps1`. Valid Unicode Path fields (`0x7075`) supply the UTF-8 name for both ZIP headers. Unmarked legacy names retain their original bytes. The script skips encrypted, split and ZIP64 archives, as well as invalid or conflicting Unicode paths. Validation compares entry order, raw names, UTF-8 flags, uncompressed sizes and stored CRCs without decompressing the files.
* **PowerShell Version:** Legacy PowerShell 5.1 is no longer supported.
* **Backup:** Always backup your images before choosing to overwrite original files, especially when using `not_safe` variants.
* **Localization:** Scripts automatically detect system language (English/Russian) for console output.
* **Validation:** GIF optimization includes a validation step to ensure the optimized file is visually identical to the source.
