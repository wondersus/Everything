<p align="center">
  <img src="Resources/Brand-64.png" width="64" height="64" alt="Everything app icon">
</p>
<h1 align="center">Everything</h1>
<p align="center"><strong>Find local files and folders quickly on Apple Silicon Macs</strong></p>
<p align="center">
  <a href="https://github.com/wondersus/Everything/releases/download/v0.21.10/Everything-0.21.10-arm64.dmg"><strong>Download 0.21.10 DMG</strong></a>
  · <a href="#get-started">Get started</a>
  · <a href="#search-recipes">Search recipes</a>
  · <a href="README.md">简体中文</a>
</p>
<p align="center">About 4 MiB · Apple Silicon · macOS 12 or later · MIT license</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark.png">
    <img src="docs/images/light.png" alt="The native Everything search window with file type filters and columns for names, paths, sizes and modification dates" width="1080">
  </picture>
</p>

If a location slips your mind, type any part of the name. Everything puts relevant file names and exact folder matches near the top. Press Space to preview a result or ⌘R to find it in Finder. The app interface is in Simplified Chinese.

**0.21.10** speeds up exact-name queries filtered by file or folder type and does less work when opening a saved index. Longer searches show a brief progress hint. [Release notes](docs/RELEASE.md)

## Get started

1. Download `Everything-<version>-arm64.dmg` from the latest release. Open the disk image and drag Everything to Applications. [Download the latest release](https://github.com/wondersus/Everything/releases/latest)
2. Open Everything. When the initial index is ready, type part of a file name or use the folder button beside the search field to find directories.
3. To search Desktop, Documents or Downloads, authorize the folder under **Settings → Privacy** (设置 → 隐私). On macOS 12 and 13, use **Search Scope** (搜索范围…) at the bottom of the window. [Permissions guide](docs/USER_GUIDE.md)

The public build uses an ad-hoc signature. The release guide covers SHA-256 checksums, first launch and upgrades. [Installation guide](docs/RELEASE.md)

## Search recipes

| Find | Paste into the search box |
| --- | --- |
| Folders named exactly Coding | `folder: exact:Coding` |
| Images inside Projects and its subfolders | `infolder:"~/Documents/Projects" pic:` |
| Swift and Rust files changed in the past week | `ext:swift;rs dm:pastweek` |
| PDFs directly inside Downloads | `parent:"~/Downloads" ext:pdf` |
| Text files containing a phrase | `ext:txt;md content:"meeting notes"` |
| Regular files with the same contents | `file: dupe:sha256` |

The native app and the bundled `wx` command share a Rust search engine. This command gets JSON results from a running instance. [More recipes and scripts](docs/EXAMPLES.md)

```sh
/Applications/Everything.app/Contents/MacOS/wx live 'folder: exact:Coding' --limit 10
```

## Work directly from the results

- **Find and organize.** Combine file types, dates and paths in one query. Keep related searches in tabs or save a query and its filters as a bookmark. Click a column header to sort the full result set by name, path, size or date.
- **Preview and act.** The native table supports keyboard navigation, multiple selection and adjustable columns. Open files, copy paths, drag items to Finder or preview a batch rename.
- **Keep the index current.** Everything follows file creation, renames, moves and deletions within the indexed scope. It can reuse a saved index when it launches.
- **Take searches with you.** Open Windows Everything EFU catalogs and export EFU, CSV, JSON, plain text or playlists. Enable HTTP or ETP when you need to query from another device. [User guide](docs/USER_GUIDE.md)

<details>
<summary>See the compact window, advanced search and keyboard shortcuts</summary>

<p align="center">
  <img src="docs/images/compact.png" alt="A compact search window with a file result list" width="480">
  <img src="docs/images/advanced.png" alt="An advanced search form with path, date, size and content filters" width="480">
</p>

| Shortcut | Action |
| --- | --- |
| ⌘F | Focus search |
| ↓ | Move from search to the result list |
| Space | Preview the selected files |
| ⌘R | Show the selection in Finder |
| ⌥⌘I | Toggle the file inspector |
| ⇧⌘F | Open Advanced Search |

</details>

## Performance in 0.21.10

| Query | Matches | 0.21.9 p95 | 0.21.10 p95 |
| --- | ---: | ---: | ---: |
| `folder: exact:Coding` | 72 | 0.922 ms | **0.030 ms** |
| `file: exact:Coding` | 24 | 1.232 ms | **0.024 ms** |
| `海岸` (sorted by relevance) | 73,800 | 3.823 ms | **3.487 ms** |

The table measures engine response on the same 148,465-item synthetic index, using an M2 Pro running macOS 27.2.1. First draw is measured separately. Every result page matched across 192 query and sort combinations for local snapshots and Windows EFU catalogs. Chinese and whole-word relevance sorting now uses 5 bytes of temporary storage per match, down from 16. [Benchmark method, UI results and validation](docs/VALIDATION.md)

## System requirements and privacy

| System | Interface |
| --- | --- |
| macOS 26 or later | Full workspace with system Liquid Glass |
| macOS 14–15 | Full workspace with system materials |
| macOS 12–13 | AppKit search window with local indexing, query syntax and EFU |

Indexing and search run on the Mac by default. Desktop, Documents and Downloads have separate permissions. Indexing follows privacy rules for Music, Photos libraries, system-managed cloud paths and the private user Library. The public build recognizes installed Smartisan Compact CNS faces and falls back to system fonts. [Index scope and privacy](docs/USER_GUIDE.md)

Everything is an independent macOS implementation. The compatibility matrix covers Windows-style queries, EFU and network protocols, with platform-specific behavior listed for each feature. [Windows compatibility](docs/COMPATIBILITY.md)

## Build from source

Use an Apple Silicon Mac with the macOS 27 SDK and a network connection to fetch Rust dependencies for the first build.

```sh
./scripts/bootstrap-rust.sh
./scripts/build.sh
open 'build/Everything.app'
```

Run `./scripts/verify.sh` in a logged-in graphical session to verify the engine, native windows, live indexing and bundle signature. [Developer handoff](AGENTS.md) · [Contributing and releases](CONTRIBUTING.md)

[Liquid Glass guide](docs/LIQUID_GLASS_GUIDE.md) · [Resource index](docs/RESOURCES.md) · [Report a problem](https://github.com/wondersus/Everything/issues/new/choose) · [MIT license](LICENSE) · [Third-party notices](Resources/THIRD_PARTY_NOTICES.txt)
