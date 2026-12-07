<p align="center">
  <img src="Resources/Brand-64.png" width="76" height="76" alt="Everything app icon">
</p>
<h1 align="center">Everything</h1>
<p align="center"><strong>Local file and folder search for Apple Silicon Macs</strong></p>
<p align="center">
  <a href="https://github.com/wondersus/Everything/releases/latest"><strong>Download the latest DMG</strong></a>
  · <a href="#get-started">Get started</a>
  · <a href="#search-recipes">Search recipes</a>
  · <a href="README.md">简体中文</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark.png">
    <img src="docs/images/light.png" alt="Everything on macOS showing files, paths, sizes and modification dates" width="1080">
  </picture>
</p>

Everything keeps a searchable index of files on your Mac. Type a fragment of a name, narrow the location or file type, and jump to the matching file in Finder. Use the same engine from the native app or the bundled `wx` command. The app interface is in Simplified Chinese.

## Get started

1. Download the Apple Silicon DMG from [Releases](https://github.com/wondersus/Everything/releases/latest), then drag Everything to Applications.
2. Launch Everything to index your local files. Search by name or use the folder button beside the field to look for directories.
3. To search Desktop, Documents or Downloads, authorize the folder under **Settings → Privacy** (设置 → 隐私). The current results remain searchable while the app adds that folder to the index.

Use **⌘F** to return to search, **↓** to enter the result list, **Space** for Quick Look, and **⌘R** to show a result in Finder. Change the global shortcut in General settings. [Installation, checksums and upgrades](docs/RELEASE.md)

## What makes it useful

- **Find the folder you meant.** Exact directory names rank first. Switch to relevance for multiword queries, or sort the entire result set by name, path, size or date.
- **Keep the scope visible.** Combine sidebar categories with search terms, file types and paths. Tabs, bookmarks and history save frequently used queries along with their filters.
- **Work directly from the list.** Browse in a native, keyboard-friendly table. Quick Look, the inspector, drag and drop to Finder, path copying and batch rename previews are available alongside the results.
- **Search your local index.** The app follows changes to authorized directories and reuses a saved snapshot at launch. It can also open Windows Everything EFU catalogs. Explicitly configured HTTP and ETP sharing are available for workflows that need them.
- **Reuse queries in scripts.** The SwiftUI/AppKit workspace and `wx` share a Rust engine. Pull JSON results from the running app, search portable EFU lists or export filtered results.

## Search recipes

| Query | Result |
| --- | --- |
| `folder: exact:Coding` | Folders named exactly Coding |
| `ext:swift;rs dm:pastweek` | Swift and Rust files changed in the past week |
| `parent:"~/Downloads" ext:pdf` | PDF files directly inside Downloads |
| `infolder:"~/Documents/Projects" ext:md` | Markdown in Projects and its descendants |
| `ext:txt;md content:"meeting notes"` | Plain text files containing the phrase |
| `file: dupe:sha256` | Regular files with matching content hashes |

[More recipes and example workflows](docs/EXAMPLES.md)

```sh
/Applications/Everything.app/Contents/MacOS/wx live 'ext:swift' --limit 10
```

## System requirements and privacy

Everything runs on Apple Silicon Macs with **macOS 12 or later**. macOS 12 and 13 use the AppKit search window. The full workspace starts on macOS 14, with system Liquid Glass on macOS 26 and later.

The public app uses the Mac system fonts and also recognizes installed Smartisan Compact CNS faces. The main window, result inspector and settings use system materials and follow the macOS appearance and accessibility options.

The index and searches stay on your Mac by default. Desktop, Documents and Downloads are separately authorized. Indexing skips system-managed cloud paths, the private user Library and protected media libraries. [Index scope, permissions and sharing](docs/USER_GUIDE.md)

Everything is an independent macOS implementation. The compatibility matrix documents Windows-style queries, EFU support and the platform-specific behavior of each feature. [Compatibility matrix](docs/COMPATIBILITY.md)

## Build and verify

Use an Apple Silicon Mac with the macOS 27 SDK and a network connection to obtain locked dependencies on the first build.

```sh
./scripts/bootstrap-rust.sh
./scripts/build.sh
./scripts/verify.sh
```

On a 108,561-item fixture, the p95 time to return a 128-row JSON page fell from 247 µs to 72 µs. The validation notes include the workload and timing boundaries. The UI guide explains the system materials, AppKit rendering and input method integration. [Validation](docs/VALIDATION.md) · [UI guide](docs/LIQUID_GLASS_GUIDE.md) · [Contributing](CONTRIBUTING.md)

[Download Everything](https://github.com/wondersus/Everything/releases/latest) · [Report a problem](https://github.com/wondersus/Everything/issues/new/choose) · [MIT license](LICENSE) · [Third-party notices](Resources/THIRD_PARTY_NOTICES.txt)
