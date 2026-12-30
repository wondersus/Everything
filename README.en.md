<p align="center">
  <img src="docs/showcase/readme-icon.png" width="160" height="160" alt="">
</p>

<h1 align="center">Everything</h1>

<p align="center">
  <strong>Native Liquid Glass file search for Mac.</strong><br>
  Open Everything and start typing. Narrow the results in the sidebar, then press Space to preview the selected file.
</p>

<p align="center">
  <strong><a href="https://github.com/wondersus/Everything/releases/download/v1.1.6/Everything-1.1.6-arm64.dmg">Download for Mac ↓</a></strong>
  · <a href="https://wondersus.github.io/Everything/?lang=en">Explore the interface ↗</a>
  · <a href="docs/handbook/README.md">Developer handbook (中文)</a>
  · <a href="README.md">简体中文</a>
</p>

<p align="center">On Macs set to Chinese, look for 奶找 in Applications. In English, the name is Everything.</p>

<p align="center">Version 1.1.6 · Apple Silicon · macOS 12 or later · Liquid Glass on macOS 26 or later · App interface in Simplified Chinese</p>

<a href="https://wondersus.github.io/Everything/?lang=en">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/showcase/hero-dark.jpg">
    <img src="docs/showcase/hero-light.jpg" width="100%" alt="The native Everything window, with file categories in the sidebar and a capsule search field above file names, locations and dates.">
  </picture>
</a>

**Keep your place as the sidebar slides.** On macOS 14 or later, press ⌃⌘S or click the sidebar button in the upper left. The search field and results move together while the selected row stays at the same height. Press again mid-slide to reverse direction.

[Classic window](docs/images/classic.png) · [Compact layout](docs/images/classic-compact.png) · [Narrow tabs](docs/images/tabs.png) · [Release notes](docs/RELEASE.md) · [Checks](docs/VALIDATION.md#115-左侧栏开合)

**Search with a few letters.** Press ⌥⌘F and type `cdng` to find `Coding`. Press it again to compare literal results without retyping. The match menu (匹配选项) also has a switch. Choose the default for launch and new tabs in Settings → General (设置 → 通用).

**Quick Look**　Press Space on a result and use ↑ ↓ to browse. Compact windows shorten the date when needed. Hover to see the full timestamp. On macOS 26 and later, you can still give the main window a solid background while keeping the glass controls.

## Find a file in one window

[▶ Watch the 7-second demo](https://wondersus.github.io/Everything/?lang=en#demo)　Type `atlas`, choose a PDF from six matches and slide open its inspector.

<p>
  <a href="docs/showcase/detail-search.png"><img src="docs/showcase/detail-search.png" width="48%" alt="The glass search field with one result for 海岸"></a>
  <a href="docs/showcase/detail-navigation.png"><img src="docs/showcase/detail-navigation.png" width="48%" alt="Dark sidebar selection and window toolbar"></a>
</p>

**Start typing on launch.** The search field has keyboard focus as soon as the window opens. Press ⌘F to return to the field after browsing results. With a Chinese input method, the placeholder clears at the first marked character and the candidate window follows the insertion point. Clear the field and the hint returns.

**Narrow the results.** Choose documents (文稿) or folders (文件夹) in the sidebar and the highlight moves to that category. The folder button beside the search field gives you a shortcut to directories. Collapsing the sidebar gives long paths more room.

**Inspect a result in place.** Select a file and click File Info (文件信息) in the toolbar. Details slide in on the right in a wide window and open in a popover in a narrow one. Press Space for Quick Look or ⌘R to reveal the file in Finder. The window follows the system’s Reduce Motion and Reduce Transparency settings. [Light and dark appearances and control details](https://wondersus.github.io/Everything/?lang=en) · [Interface design and checks, in Chinese](docs/LIQUID_GLASS_GUIDE.md)

## Searches to try

| What you remember | What to type |
| --- | --- |
| A folder named Coding | `folder: exact:Coding` |
| Part of a path under Desktop | `desktop/coding/taoan` |
| HEIC and DNG originals under Pictures | `infolder:"~/Pictures" ext:heic;dng` |
| PDFs whose names start with Report-01 | `Report-01*.pdf` |
| Markdown files edited in the past week | `ext:md dm:pastweek` |

New profiles sort by relevance. The local index follows moves and renames, and you can bookmark a search. In a 1.1.4 candidate build on an M2 Pro, the median time from typing to first paint was **34.4 ms** across 20 samples in a real window with 108,561 synthetic entries and no input delay. [More search examples](docs/EXAMPLES.md) · [Measurements and methodology](docs/VALIDATION.md#114-连续操作和索引安全)

## Install on your Mac

1. Open `Everything-1.1.6-arm64.dmg` and drag `Everything.app` to Applications. If you’re upgrading, quit the old version first and replace it. Your index and preferences carry over. The public build is ad-hoc signed and has not been notarized by Apple. [Release files and SHA-256 checksums](https://github.com/wondersus/Everything/releases/tag/v1.1.6) · [Installation and upgrades, in Chinese](docs/RELEASE.md#安装字体和升级)
2. Follow the welcome guide to enable Full Disk Access and reopen Everything, or choose 稍后 (Later) to start with readable files. You can reopen the guide from 帮助 → 完全磁盘访问指南… (Help → Full Disk Access Guide). You can grant Desktop, Documents, Downloads, Movies, Music and Pictures individually. Apps remain searchable by name. Everything skips the files inside app bundles. [Scope and privacy](docs/USER_GUIDE.md#本地文件和隐私)
3. Use native Liquid Glass on **macOS 26 and later** and standard materials on **macOS 14–15**. In the classic AppKit window on **macOS 12–13**, choose 搜索范围 (Search Scope) for folder permissions. The public build uses Smartisan Compact CNS if installed, with system fonts as the fallback.

## Continue development with an AI agent

Follow one query from a [ten-row EFU fixture](docs/handbook/example.efu) through indexing, ranking, and a native window. The [developer handbook in Chinese](docs/handbook/README.md) includes seven chapters, a [machine-readable task map](docs/handbook/routes.json), [performance experiments](docs/handbook/PERFORMANCE.md), and the [product site sources](site/README.md). [Download the current development ZIP](https://github.com/wondersus/Everything/archive/refs/heads/main.zip) for the latest source and guides. The tagged archive preserves the release source.

Give your agent a task and the starter prompt. The guide walks it through a clean build, synthetic test data, the relevant code paths, and verification in a real macOS window. It includes an English starter prompt and tested commands. [AI developer guide](docs/AGENT_GUIDE.md) · [Repository agent instructions](AGENTS.md)

<details>
<summary><strong>Command line, offline EFU catalogs and building from source</strong></summary>

While Everything is running, its bundled CLI can query the same live index.

```sh
/Applications/Everything.app/Contents/MacOS/wx live 'folder: exact:Coding' --limit 10
```

Open an EFU file exported from Windows Everything to search its catalog offline. This is an independent Mac implementation. The compatibility matrix documents differences in query syntax, protocols and filesystem behavior. [User guide](docs/USER_GUIDE.md) · [Compatibility](docs/COMPATIBILITY.md) · [Origins](docs/ORIGINS.md)

Build on an Apple Silicon Mac with the macOS 27 SDK.

```sh
./scripts/bootstrap-rust.sh
./scripts/build.sh
open build/Everything.app
```

Run `./scripts/verify.sh` in a logged-in graphical session to exercise the engine, folder access and native windows. [Contributing](CONTRIBUTING.md)

</details>

[Report an issue](https://github.com/wondersus/Everything/issues/new/choose) · [MIT license](LICENSE) · [Third-party notices](Resources/THIRD_PARTY_NOTICES.txt)
