<p align="center"><img src="Resources/Brand-64.png" width="64" height="64" alt=""></p>
<h1 align="center">Everything</h1>
<p align="center">Find files on your Mac by name, folder, or the part of a path you remember.</p>
<p align="center">
  <strong><a href="https://github.com/wondersus/Everything/releases/download/v0.21.16/Everything-0.21.16-arm64.dmg">Download 0.21.16 for Apple Silicon</a></strong>
  &nbsp;·&nbsp; <a href="https://github.com/wondersus/Everything/releases/latest">Release notes and checksums</a>
  &nbsp;·&nbsp; <a href="README.md">简体中文</a>
</p>
<p align="center">macOS 12 and later · Simplified Chinese interface · MIT license</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark.png">
    <img src="docs/images/light.png" width="960" alt="The Everything workspace with file types in the sidebar and results showing name, location, size and modification date">
  </picture>
</p>

Type `coding` to bring folders named `Coding` to the top. If you remember part of a location, enter `desktop/Projects/Design` to match the path. Press ↓ to enter the results, Space to preview a file, or ⌘R to reveal it in Finder. Everything follows moves and renames within the search scope and reopens its saved local index on launch.

[Install and set search scope](#install-and-set-search-scope) · [Search recipes](#search-recipes) · [0.21.16 performance](#performance) · [Command line and offline catalogs](#command-line-and-offline-catalogs) · [Build from source](#build-from-source)

## Install and set search scope

1. Open the DMG, drag **Everything** to Applications and launch it from there. Try a familiar file name when the initial index is ready. The release includes a source archive and SHA-256 checksums. Public builds use an ad-hoc signature and have not been notarized by Apple. [Installation and verification guide, in Chinese](docs/RELEASE.md)
2. **Only need your Desktop?** Open Settings → Privacy (设置 → 隐私) and choose 授权桌面… to grant access to that folder. Documents and Downloads have separate controls. On macOS 12–13, open Search Scope (搜索范围…) at the bottom of the window.
3. **Need other local disks?** From the permission reminder, open System Settings, grant Full Disk Access to the copy in Applications and relaunch Everything. Choose Later (稍后) to search the current scope. To reopen the reminder, click the exclamation mark to the right of the Everything name, or beside the app icon in the classic window. [Folder scope and permissions after an upgrade](docs/USER_GUIDE.md#本地文件和隐私)

Images, audio and video in ordinary project folders are searchable by name. The index skips personal media directories such as Music, Pictures and Movies, Photos libraries, the user Library, iCloud and file-provider locations. Searches read text or compute SHA-256 hashes on demand. [Indexing and privacy](docs/USER_GUIDE.md#本地文件和隐私)

## Search recipes

| What you remember | Paste into the search field |
| --- | --- |
| The folder is named exactly Coding | `folder: exact:Coding` |
| The report name starts with Report-01 and ends in .pdf | `Report-01*.pdf` |
| The PDF is directly inside Downloads | `parent:"~/Downloads" ext:pdf` |
| The design notes changed in the past week | `design ext:md;pdf dm:pastweek` |
| The image is somewhere under Projects | `infolder:"~/Documents/Projects" pic:` |
| The text mentions “meeting notes” | `ext:md;txt content:"meeting notes"` |
| Two videos have identical contents | `ext:mov;mp4 file: dupe:sha256` |

Results are ranked by relevance by default. Click a column heading to sort by size or modification date. Select multiple results to copy their paths, drag them to Finder or preview a batch rename. Save a recurring search as a bookmark, or press ⌘T to keep one query open while working on another. ⇧⌘F opens the advanced search form. ⌘/ opens syntax help with runnable examples. [More search recipes](docs/EXAMPLES.md)

<details>
<summary>See advanced search and the compact window</summary>

<p align="center"><img src="docs/images/advanced.png" width="640" alt="Advanced search form for combining keywords, directories, file types and dates"></p>
<p align="center"><img src="docs/images/compact.png" width="480" alt="Search field and results table in a narrow window"></p>

</details>

## Performance

| Operation | Versions compared | Before → after |
| --- | --- | ---: |
| Search names by a narrow prefix with `startwith:source-099` | 0.21.15 → 0.21.16 | 11.437 → **0.082 ms**, engine p95 |
| Find reports with the wildcard `Report-01*.pdf` | 0.21.15 → 0.21.16 | 1.905 → **0.233 ms**, engine p95 |
| Plan index updates under lock for 4,096 create events and attribute changes to 4,096 distinct indexed files | 0.21.15 → 0.21.16 | 1,380.271 → **6.289 ms**, median of 5 runs |
| Type an ordinary query and draw the first results, 100,000 files and 0 ms debounce | 0.21.15 → 0.21.16 | 56.21 → **50.99 ms**, window median |
| Find 72 folders matching `folder: exact:Coding` in a 148,465-item index | 0.21.9 → 0.21.10 | 0.922 → **0.030 ms**, engine p95 |
| Retrieve 4,096 JSON results from an 8,192-entry EFU catalog via local IPC | 0.21.12 → 0.21.13 | 115.39 → **2.64 ms**, median round trip |
| Launch, then return to the main window 133 times within the app | 0.21.14 → 0.21.15 | 134 → **1 permission check** |

The 0.21.16 prefix tests used an M2 Pro, 160,000 synthetic files, 36 directories and four query threads. We alternated versions across 40 samples after warmup. The narrow prefix `source-099` was about 139× faster at engine p95. The broader `IMG*` query went from 2.564 to 2.023 ms. The p95 is the time by which 95% of sampled queries completed. [Reproduce the prefix benchmark](Tests/benchmark_prefix.py)

The 219× improvement for batch changes measures time spent building the update plan while holding the index lock. The IPC round trip includes receiving the entire response. See the validation log for typing-to-first-results latency, memory measurements and fixture sizes. [Benchmarks and validation](docs/VALIDATION.md)

## Command line and offline catalogs

The app bundles a CLI called `wx`. With Everything running, this command returns up to ten JSON results from the live index.

```sh
/Applications/Everything.app/Contents/MacOS/wx live 'folder: exact:Coding' --limit 10
```

Open a Windows Everything EFU catalog to search names and paths even when the original drive is disconnected. Export results as EFU, CSV, JSON, plain text or a playlist. HTTP and ETP services can be enabled explicitly to query from another device. [CLI, export and sharing guide](docs/USER_GUIDE.md)

## System requirements and compatibility

| Apple Silicon Mac | Interface |
| --- | --- |
| macOS 26 and later | Full workspace with system Liquid Glass |
| macOS 14–15 | Full workspace with system materials |
| macOS 12–13 | Classic AppKit window with local indexing, path search, relevance sorting, EFU and Reveal in Finder |

Everything is an independently developed macOS implementation. The compatibility matrix documents Windows Everything query syntax, catalog support and protocol and filesystem differences. The public build uses locally installed Smartisan Compact CNS fonts when available and falls back to system fonts. [Windows compatibility matrix](docs/COMPATIBILITY.md) · [Project origins](docs/ORIGINS.md)

## Build from source

Use an Apple Silicon Mac with the macOS 27 SDK. The first build needs a network connection to fetch the Rust toolchain and dependencies.

```sh
./scripts/bootstrap-rust.sh
./scripts/build.sh
open build/Everything.app
```

Run `./scripts/verify.sh` in a logged-in graphical session to check the search engine, privacy scopes, native windows and bundle identity. [Developer handoff](AGENTS.md) · [Contributing and releases](CONTRIBUTING.md) · [Native interface design guide](docs/LIQUID_GLASS_GUIDE.md)

[Report an issue](https://github.com/wondersus/Everything/issues/new/choose) · [MIT license](LICENSE) · [Third-party notices](Resources/THIRD_PARTY_NOTICES.txt)
