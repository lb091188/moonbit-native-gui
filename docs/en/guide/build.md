# Build & run

The rationale and the per-platform field records live in the "Build & linking" section of [experience/adaptation/common.md](https://github.com/lb091188/moonbit-native-gui/blob/master/experience/adaptation/common.md).

## 1. Install the MoonBit toolchain

```sh
# Linux / macOS
curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash
# Windows (PowerShell)
irm https://cli.moonbitlang.com/install/powershell.ps1 | iex
```

Then check `moon version --all`: moon / moonc / core must come from the same install. A `moon upgrade` that dies halfway in a non-interactive terminal swaps the binaries but leaves `~/.moon/lib/core` behind, and the mixed versions surface as "no method" on code that is fine.

## 2. Install the development dependencies

The library draws its own pixels over native FFI, so a build needs three things: **a C toolchain, pkg-config and — on Linux — the GTK3 / Pango / FontConfig / X11 development packages**. The link prebuild has been a MoonBit script since 2026-11-11, and since 2026-11-13 the prebuilds of `gui`, `gui-media`, `gui-gpu`, `gui-webview`, `ffmpeg-mbt` and the probe module are all mbtx — builds **do not need Python** (it was a hard dependency in the prebuild.py era).

- Newer moon builds print a "Legacy stdin JSON ... deprecated" migration warning for every workspace member that declares a prebuild: our scripts already take all input through `MOON_*` environment variables and never read stdin. The warning is moon's uniform notice for prebuild-declaring workspace members, does not affect the build, and disappears once moon removes the stdin compatibility channel; downstream consumers of the library never see it.
- Since moon 0.1.20261207, a manifest that configures `link` without declaring `pkgtype` gets Warning 0027: `ffmpeg-mbt` now declares `pkgtype(kind: "library")` explicitly; the registry's older archive still shows that warning to downstream projects until the next `ffmpeg-mbt` release ships the fix.

### Linux (Debian / Ubuntu family)

```sh
sudo apt install build-essential pkg-config \
  libgtk-3-dev libpango1.0-dev libfontconfig1-dev libx11-dev
```

Add only what you use: `libwebkit2gtk-4.1-dev` for the embedded WebView (`@web`); `libavformat-dev libavcodec-dev libswscale-dev libswresample-dev libavutil-dev` for the media modules (`NoahLiu/gui-media` / `ffmpeg-mbt`).

**A C++ compiler is mandatory too**: `gui/text/dwrite_text.cpp` is compiled on **every** platform (off Windows it becomes an empty translation unit, which keeps the archive from defining things twice), so `build-essential` really has to bring g++ — a machine with only gcc fails with `cc: error trying to exec 'cc1plus'`, fixed by `sudo apt install g++`.

(Historical, resolved.) While the prebuild was a Python script, machines whose `python` pointed at 2.7 failed every native build before it started; the prebuild is now MoonBit and this is kept for the record.

### Older distributions (deepin 20.9 / Debian 10 base) — supported tier, one self-rescue patch for the build

This tier is a support target (reinstated 2026-12-08 — the build chain was verified end to end on the reporting machine after three rounds of fixes), but the build needs the self-rescue patch in the last bullet; field notes kept for reference:

- **Interpreter**: ~~if `python` points at 2.7, apply the first row of §6~~ resolved by the MoonBit prebuild; builds no longer invoke Python.
- **A C++ compiler is mandatory**: `gui/text/dwrite_text.cpp` is compiled on all platforms; without g++ you get `cc1plus`.
- **Development packages**: the apt list above uses the same package names on a Debian 10 base (GTK 3.24 / Pango 1.42).
- **Two capabilities degrade**: the WebView probes for `webkit2gtk-4.1`, and Debian 10 only ships 4.0 → the prebuild emits a placeholder archive (a dedicated `-DWB_PLACEHOLDER` compile) instead, so linking succeeds and the capability reports unavailable. The media module supports system **FFmpeg from 4.x onward** — the stub splits on `LIBAVCODEC_VERSION_MAJOR`: 4.x uses `channel_layout`/`swr_alloc_set_opts`, 5.0+ uses `ch_layout`/`swr_alloc_set_opts2`; measured on deepin 20.9 (FFmpeg 4.x) on 2026-12-07: compiles, audio decodes with sound and video plays.
- **The pthread wall for non-GUI executables is fixed in this library**: the MoonBit runtime (mimalloc) references the `pthread_setspecific` family; before glibc 2.34 pthread is a separate library that must be linked explicitly with `-lpthread`. The GUI chain's prebuild system-library tail has always carried it; non-GUI executables (envprobe, yoga bench, i18n_cli, icon_convert and their consumers) carry it in their own `moon.pkg` since 2026-11-22.
- **One toolchain floor remains**: `~/.moon/lib/runtime/thread_pool.c` uses `posix_spawn_file_actions_addchdir_np` (a glibc 2.29+ symbol); on 2.28 it compiles with a warning only, and at link time only executables that actually use the MoonBit runtime thread pool hit an `undefined reference`. The `SYS_pidfd_open` wall reported in the previous round is gone with moon 0.1.20261119 (measured compiling the runtime C on the same box and version, 2026-11-22). Self-rescue: add one line `#define posix_spawn_file_actions_addchdir_np(...) ENOSYS` to `~/.moon/lib/runtime/thread_pool.c` — that file is a user-space copy installed by moon; a moon upgrade overwrites it, just re-apply. Verified 2026-12-07: the full workspace links with the patch on the reporting machine; the root fix is tracked upstream as [moonbitlang/moon#2737](https://github.com/moonbitlang/moon/issues/2737).

### macOS

Xcode's command line tools are all you need — no GTK, no brew. Windows, text and image decoding go through the system Cocoa / CoreText / ImageIO frameworks: prebuild compiles the Objective-C stubs itself and emits the `-framework` flags.

```sh
xcode-select --install
```

The media module takes our own arm64 archive by default (§10 "Dependency source policy"), so the build is distributable; to borrow Homebrew for a faster dev loop, set `NATIVE_GUI_FFMPEG_DEP=system` — that build is not distributable.

### Windows (10 / 11, x64)

The MSVC C++ toolchain — the "Desktop development with C++" workload of VS 2022 Build Tools (builds do not depend on Python):

```powershell
winget install Microsoft.VisualStudio.2022.BuildTools -e --override "--quiet --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
```

moon **locates MSVC out of the box** on Windows: plain PowerShell / Git Bash can `moon run` directly, without the "x64 Native Tools Command Prompt" or a manual `call vcvars64.bat`. "Also install CMake and ATL" belongs to the old CMake-based build chain and does not apply here.

## 3. Verify the environment

```sh
moon version --all                 # the three pieces come from one install
pkg-config --modversion gtk+-3.0   # Linux: a version number = dev packages present
cc --version                       # Linux / macOS: a C toolchain is reachable
```

Windows has no pkg-config step; the check there is simply that `moon build --target native` gets through linking.

## 4. Build and run

### In your own project

```sh
moon add NoahLiu/native-gui
moon run . --target native
```

Link parameters are emitted by the library's prebuild to every main package that depends on it. `moon.pkg` carries no `link` section and no `cc-link-flags` — hand-writing them conflicts with prebuild (§8).

### In this repository

The repo is a `moon.work` workspace holding the library, the probes, five sub-modules, seven examples and the tools. **Know which of the two modes you are in:**

```sh
# Just want to see it run: skip the workspace, the example resolves the published library from the registry
cd examples/hello && MOON_WORK=off moon run .
```

That resolves only this example's own dependency closure (`native-gui` + `yoga-mbt` + transitive deps) and **runs no other member's prebuild** — whether the media, probe or ffmpeg packages are installed stops mattering. The price is that you get the published version, not the code in your working tree — **including the library's prebuild script, which comes from the published archive**: a fix to that script only reaches this path once the module is republished (measured: on deepin 20 the workspace build gets through prebuild on the Python 3.7 baseline, while `MOON_WORK=off` still reports the old archive's `missing_ok`).

```sh
# Want to run against your own changes to the library: stay in the workspace (the default)
cd examples/hello && moon run .
```

That requires the whole workspace module graph to get through: moon runs the prebuild script of every member that declares one, and any non-zero exit blocks the build — so the §2 development packages (including the five `libav*-dev` ones for media) must all be installed. Either way, **name the modules you build; don't sweep the whole workspace**: a bare `moon test` also pulls in examples / experiment / the media modules, which have platform-coverage gaps that are not library defects.

```sh
cd gui && moon check                       # library gate: zero errors, zero warnings
cd gui && moon test ui render text theme icons sys input win dbus chart mdview style base shell widget
cd examples/hello && moon run .            # any example: cd in and run
moon build examples/components --target native   # from the repo root, by path
```

### Artefact locations and release builds

```sh
moon build examples/hello --target native --release --strip
```

Artefacts follow the module name: `_build/native/<debug|release>/build/<module>/<module>.exe`. MoonBit's native backend **appends `.exe` on all three platforms** (Linux and macOS included) — rename it when you use it. On macOS, `scripts/make_app.sh` wraps the artefact into a `.app`.

## 5. Rather not build: prebuilt binaries

GitHub Releases carries two entries: **Binaries** (tag `bin`, published automatically by `release-bin.yml`) — three per-platform zips (`bin-windows-x64.zip` / `bin-macos-arm64.zip` / `bin-linux-x64.zip`), each bundling the hello / components / browser / audio / video demo apps plus third-party notices; walkthrough and runtime requirements in [experience.md](experience.md). In China, get it from the [Gitee mirror](https://gitee.com/noahliu0911/moonbit-native-gui/releases/tag/bin). The other entry, `vendor-v1`, holds the **build-time vendor inputs** (see §10).

So "let me just see it" still means building one example per §4 — `examples/hello` needs nothing beyond the dependency list in §2.

## 6. Failure → fix

| Symptom | Cause | Fix |
|---|---|---|
| Running `examples/hello` in this repository, but prebuild complains about a dependency of **another module** (e.g. the `[ffmpeg prebuild]` section reporting `dev package missing` / `pkg-config: libavformat`) | not a broken example dependency: moon runs the prebuild script of **every** module in the workspace module graph that declares one, and any non-zero exit blocks the whole build. The media module hard-fails on Linux (its Windows / macOS branches degrade to empty link entries) | install what it prints: `sudo apt install -y libavformat-dev libavcodec-dev libswresample-dev libavutil-dev libswscale-dev`; or to run an example without any of that, `MOON_WORK=off moon run .` (bypasses the workspace — see §4) |
| `cc: error trying to exec 'cc1plus': execvp: No such file or directory` (while compiling `dwrite_text.cpp`) | no C++ compiler on the machine: `gui/text/dwrite_text.cpp` is compiled on all three platforms, and off Windows it still needs a compiler to produce an empty translation unit | `sudo apt install g++` (`build-essential` is supposed to pull it in; install it explicitly if the box only has gcc) |
| A prebuild error that is already fixed in this repository reappears verbatim (same line numbers) under `MOON_WORK=off` | that path runs **the copy of the script inside the published archive** (`examples/<example>/.mooncakes/NoahLiu/native-gui/scripts/prebuild.py`), and the registry side cannot be rewritten | to verify a fix, drop `MOON_WORK=off` and build in the workspace; for consumers to get it there is only one way — **republish the module**, since the script ships inside the package and is part of the public surface |
| `~/.moon/lib/runtime/process.c: error: 'SYS_pidfd_open' undeclared` | the floor is in the **runtime C sources that ship with the MoonBit toolchain**: they use `SYS_pidfd_open` unconditionally, and that macro comes from glibc's syscall table, frozen when glibc was built — so an old glibc lacks it even with new kernel headers, and upgrading `linux-libc-dev` cannot add it. Not a library defect; this library's prebuild and stubs have already compiled by then. The wall is gone since moon 0.1.20261119 (measured compiling the runtime C on deepin 20.9) | use a machine or distribution with a newer glibc, or upgrade moon; this tier is **not a supported target** — self-rescue notes are in §2 "Older distributions" |
| `ffmpeg_stub.c: error: 'AVCodecContext' has no member named 'ch_layout'` + `implicit declaration of 'swr_alloc_set_opts2'` | the system headers are FFmpeg 4.x: only 5.0+ headers changed the channel field to the `ch_layout` struct and the resampler allocation to `swr_alloc_set_opts2`; 4.x still has `channel_layout`/`swr_alloc_set_opts` | update to master (the stub splits on `LIBAVCODEC_VERSION_MAJOR`, FFmpeg 4.x onward is supported); or install FFmpeg 5+ dev packages |
| a wall of `undefined reference to 'pthread_setspecific'` (mimalloc `mi_*` / static.c) followed by `collect2: ld returned 1 exit status` | before glibc 2.34 pthread is a separate library that must be linked explicitly with `-lpthread`: non-GUI executables lack it on the link line, and the MoonBit runtime (mimalloc) references it; the GUI chain's prebuild system-library tail has always carried it | update to master (non-GUI executables carry `cc-link-flags: -lpthread` in their `moon.pkg` now); as a temporary self-rescue, wrap the compiler with `-pthread` |
| linking the browser example or a webview probe explodes with a wall of `undefined reference to 'wb_*'` | `libwebkit2gtk-4.1-dev` cannot be installed and master is older: the placeholder archive was never emitted after the probe failed, leaving `wb_*` dangling | update to master (on probe failure the prebuild emits a `-DWB_PLACEHOLDER` placeholder archive — linking succeeds, the capability reports unavailable); for a real engine install `libwebkit2gtk-4.1-dev` |
| prebuild prints the `[gui prebuild]` hints "dev package missing" and "degraded to placeholder stub" on stderr and keeps going, the build does not fail | development packages incomplete: prebuild degrades — the placeholder stubs only keep link symbols defined, rendering falls back to the pure MoonBit rasterizer and text measurement to the built-in estimator (see §12, the three-tier split). Tests still run, but visual output and real font metrics are not comparable | for development and real use, install the apt list from §2 and re-run `moon build` (add `moon clean` if it still links the old result); for tests and logic assertions only, the degrade hint can be ignored |
| `moon install <tools pkg>` on Windows (or `moon build --release`) fails with `LNK2019: unresolved external symbol __imp_FindWindowW` and friends, **while the same `moon build` without `--release` is green** | the two build profiles do not link the same way: debug gets an explicit list of system libraries appended by moon (`libcmt kernel32 shell32 user32 dbghelp …`), release has only `/link /LIBPATH:` and relies on each object's `/DEFAULTLIB`. A module that **does not declare a prebuild** (`tools/native-gui-tools` and the like) receives no `link_configs`, so the Win32 symbols stay unresolved | write `#pragma comment(lib, "user32.lib")` in the `.c` that uses the API — MSVC stores `/DEFAULTLIB` in that translation unit's `.drectve` section, so the library comes along as soon as the linker pulls the object in, with zero configuration for dependents. Library modules that do have a prebuild still add the library to their link line per §8 |
| Linking on Windows fails with `error LNK2019: unresolved external symbol __imp_SetDeviceGammaRamp` (or any `__imp_*`), followed by `fatal error LNK1120` | an `__imp_` prefix marks a Win32 **imported function**: the stub compiles, but the `.lib` that exports it is not on the link line. `SetDeviceGammaRamp` lives in `gdi32.lib`, which the sys package's Windows branch in the old `prebuild.py` (now prebuild.mbtx) did not carry; since `sys_stub.obj` cannot be linked in, every executable that uses sys stops on the same symbol | update to current master (`gdi32.lib` has been added to the sys package). When you add your own Windows call, look up its owning library first: DC and message loop → `user32`, DC drawing and the gamma ramp → `gdi32`, registry → `advapi32`, `ShellExecuteW`/`SH*` → `shell32`, COM basics → `ole32`, `SysAllocString` → `oleaut32`, WMI GUID constants → `wbemuuid` |
| MSVC prints a flood of `warning C4090: different const qualifiers` / `C4113: different parameter lists` / `C4133: incompatible types` (warnings only — they do not fail the build) | the stub's COM idioms diverge from the SDK header in three ways: a `const` Vtbl assigned to a non-`const` `lpVtbl`, one implementation function reused across vtables of different interfaces (the `self` parameter type has to be written per interface), and `LPWSTR*` where the SDK declares `LPCWSTR*` | nothing breaks, but each line marks a slot the runtime will call through the SDK's signature — fix the stub against `include/WebView2.h` line by line; all three families are now clean in `modules/gui-webview/webview/webview2_stub.c` |
| `Package 'webkit2gtk-4.1' not found`, and only `@web` is unusable | not a defect, by design: without webkit, `@web` degrades to a placeholder and the capability reports `Unsupported` rather than breaking the whole link | install `libwebkit2gtk-4.1-dev` if you need the embedded browser |
| `moon.mod.json ... is no longer supported` | a third-party package in the dependency cache still ships the old manifest (the registry side cannot be rewritten) | run `moon fmt` over each `.mooncakes/**/moon.{mod,pkg}.json` until resolution converges (what CI does) |
| You edited `gui/<pkg>/*.c` but behavior is unchanged, and `moon build` says `no work to do` | a stub edit does not necessarily trigger a relink | §9 |
| prebuild hangs on a download or reports a sha256 mismatch | a vendor file is missing and no mirror is reachable | §10: point `NATIVE_GUI_VENDOR_BASE` at a mirror, or place the file by hand |
| audio / video on Windows reports a missing DLL | the FFmpeg runtime DLLs are not in place | §10 "Windows runtime FFmpeg DLLs" |
| `Failed to acquire file lock` | another moon process holds the build directory (IDE and terminal running at once) | wait for it to finish |

`moon check` does not execute prebuild — it only type-checks and lints. So "check is green, build fails immediately" is almost always one of the prebuild rows above; don't go reading library source for it.

## 7. Where linking comes from

- moon runs each module's prebuild hook at build time (`options(--moonbit-unstable-prebuild)` in `moon.mod` pointing at `scripts/prebuild.mbtx`). It emits `vars` and `link_configs` for the current system and propagates them automatically to every main package that depends on this library module. The script is executed by moon's bundled MoonBit runner — the machine needs no interpreter at all.
- prebuild also probes system libraries: on Linux it looks for GTK3 / Pango / FontConfig / X11, `webkit2gtk-4.1` for the embedded WebView, and ffmpeg for the media module. If GTK is not found, prebuild degrades — placeholder stubs keep link symbols defined and a hint goes to stderr (behavior in §6 and §12); if webkit is not found, `@web` degrades to a placeholder implementation and the capability reports `Unsupported`, instead of failing the whole link.
- prebuild diagnostics on stderr are uniform yoml-style blocks — a section header line, an event line, then details indented with `  - `, all in English; stdout carries only the JSON that moon parses, everything human-readable goes to stderr.
  - yoml-style means indented plain-text lists — no braces or quotes, directly readable in a terminal.
  - Section names map to modules: `[gui prebuild]` main library linking, `[env prebuild]` probe module, `[ffmpeg prebuild]` media decoding, `[media prebuild]` audio, `[webview prebuild]` embedded browser, `[gpu prebuild]` GPU backend.
- The result: link flags are never written by hand and should not be — the prebuild supplies them.

## 8. Notes for contributors

- Library packages carry no `link` section — moon would generate an `.exe` without a `main`, and the build fails.
- Never hand-write `cc-link-flags` — linking is emitted entirely by prebuild; manual edits conflict with it.
- New platform C capabilities follow the "single `stub.c`, multiple branches + prebuild macros" layout; see `gui/win/stub.c` for precedent. The link flags still belong to prebuild.
- In a Windows branch, every newly used Win32 API needs its owning `.lib` added to that package's Windows link line in `gui/scripts/prebuild.mbtx` in the same batch — compiling a stub does not resolve imports, so a missing library only shows up at link time as `LNK2019 __imp_*` (see §6).
- Modules without a prebuild (`tools/native-gui-tools` and other standalone modules) have no `link_configs` to emit; put `#pragma comment(lib, ...)` in the `.c` instead and let `/DEFAULTLIB` ride along in the object's `.drectve` section — precedents are `tools/native-gui-tools/inst/inst_stub.c` (user32) and `modules/ffmpeg-mbt/src/ffmpeg_win_dll.c` (delayimp).

The rules for aligning FFI declarations with trampolines are in `.agents/skills/moonbit-c-binding/`.

## 9. The one pitfall: editing a C stub doesn't relink

moon compiles `.c` / `.cpp` native stubs into a static library, so changing stub code does not necessarily trigger a relink: `moon build` may report `no work to do` and keep running the old exe, and `moon test` binaries link the stale archive the same way. In both cases the symptom is "the code changed but the behavior didn't", and an old crash may still be there.

**Tell**: you edited `gui/<pkg>/*.c` or `.cpp`, but `moon build` says there is nothing to do and the behavior is unchanged.

**Fix**, pick one:

```sh
moon clean                 # full rebuild, the easiest path
# or delete only the matching artifacts (paths vary with build layout and target):
rm -rf gui/_build/native/**/build/<pkg>/     # recompile this package
rm -rf _build/native/debug/build/examples/<example>/<example>   # relink this example
```

Then run `moon build` / `moon test` again: the stub is recompiled and a fresh exe is linked.

**Modules with prebuild-compiled archives have one more layer**: `modules/gui-webview/webview/webkit_stub.c` does not go through native-stub — the prebuild compiles it into `libgui_webview*.a` (`..._mac.a` on macOS) inside the prebuild's output directory. The archive name embeds the first 8 hex of the source's sha256: source changes → archive name changes → `link_flags` change → moon invalidates the link target and the exe relinks. All three steps matter (if the archive is rebuilt but `link_flags` stayed the same, moon does not relink and the exe keeps running the old stub — verified the hard way on a real machine). The surest way to tell "did my change get in" is by symbols:

```sh
nm modules/gui-webview/build/libgui_webview.a | grep -c gtk_file_chooser_native_new
```

A symbol referenced by the new code is always 0 in a stale archive; for the exe use `nm -D <exe> | grep <symbol>` (GTK/WebKit symbols are dynamically linked and appear as undefined). When in doubt after editing such a stub: `rm -rf modules/gui-webview/build && moon clean`.

When debugging, first reproduce with a new main target: a fresh target is always linked fresh. If main runs fine but the test crashes, the test binary almost certainly linked a stale archive, not a logic bug. The finer per-platform records are in [experience/adaptation/common.md](https://github.com/lb091188/moonbit-native-gui/blob/master/experience/adaptation/common.md).

## 10. Vendored large files and mirrors

Three third-party files — plus both FFmpeg runtime archives (the Windows dll zip and the macOS arm64 dylib tarball) — are kept out of git; committing them would permanently bloat the git history. They are downloaded by **each module's own prebuild** when missing. Anything already in place is left alone; prebuild only fills gaps.

| File | Downloaded by | When |
|---|---|---|
| `WebView2LoaderStatic.lib` (11 MB), `WebView2.h` (2.8 MB) | `modules/gui-webview/scripts/prebuild.mbtx` | **Windows only**; Linux / macOS skip them and save 14 MB |
| `miniaudio.h` (4 MB) | `modules/gui-media/scripts/prebuild.mbtx` | Whenever missing (every platform compiles it); an already-present file is sha-verified too, and re-fetched if corrupted |
| `wgpu-*-release.zip` (30–64 MB, wgpu-native shared library + headers) | `modules/gui-gpu/scripts/prebuild.mbtx` | Whenever the `vendor/` `.ok` marker is missing (per-platform asset); extraction shells out to system unzip (PowerShell `Expand-Archive` on Windows) |
| `ffmpeg-windows-x64-9.0-lgpl-shared.zip` (~64 MB, 7 dlls) | `modules/ffmpeg-mbt/scripts/prebuild.mbtx` | **Windows only**, when the runtime dlls are missing; falls back to BtbN upstream |
| `ffmpeg-macos-arm64-9.0.2-lgpl-shared.tar.gz` (~10 MB, 5 dylibs + headers) | same script | **macOS arm64 only**, when `vendor/mac` is missing. Preferred by default (the release form); `NATIVE_GUI_FFMPEG_DEP=system` is what routes through brew |

Those two FFmpeg archives are **built by us**, not upstream artefacts (macOS is compiled from source with an LGPLv3, `@rpath`-only closure; the Windows zip repackages the runtime dlls from a BtbN lgpl-shared build). Their license texts and the LGPL source-offer obligation are recorded in [THIRD-PARTY-NOTICES.md](/THIRD-PARTY-NOTICES.md).

- **Verification first**: a file is written only if its sha256 matches the constant in that prebuild script, so any mirror is verifiable.
- **Mirrors**: GitHub Release → Gitee, with no latency probing, tried **serially in order** (a file is kept only after its sha256 verifies; the parallel-race form of the py era was retired with the mbtx port).
- **Timeouts**: an overall **budget** per download on top of socket-level timeouts (which do not cover DNS stalls or a slow trickle — relying on them alone can hang a build). The budget scales with size: 60 s for `miniaudio.h` and the WebView2 pair, **240 s** for the mac archive, **480 s** for the 64 MB Windows dll archive — otherwise "data still flowing, budget already spent" kills that path.
- **Swapping or adding a source**: edit one line of `vendor_bases` in `modules/gui-webview/scripts/prebuild.mbtx`, `modules/gui-media/scripts/prebuild.mbtx` and `modules/ffmpeg-mbt/scripts/prebuild.mbtx` (the ffmpeg copy handles the dll archive with the same mirror and timeout rules). The three copies are deliberate — every module must be able to publish standalone. **The Gitee user differs from GitHub** (the repo lives under `noahliu0911` on Gitee vs `lb091188` on GitHub); copying the wrong one returns 404, and it only shows up when GitHub is unreachable.
- **Intranet and offline**: the `NATIVE_GUI_VENDOR_BASE` environment variable takes a single base or a comma-separated list, tried first (when set, only the custom sources are used — no external parallelism). You can also place the files at their target paths by hand.
- When every source fails, behaviour splits by module: `gui-webview` / `gui-gpu` / `gui-media` only warn and keep going (the first two still link through a placeholder build; for `gui-media` the missing `miniaudio.h` surfaces at that package's own compile step, on the same screen as the hint), while `ffmpeg-mbt` aborts — quietly building a stub that links but has no decoder at runtime is worse.

Licenses and provenance: [THIRD-PARTY-NOTICES.md](/THIRD-PARTY-NOTICES.md).

### Dependency source policy (ffmpeg)

All three platforms share one switch, `NATIVE_GUI_FFMPEG_DEP`:

| Mode | Linux | macOS | Windows |
|---|---|---|---|
| `auto` (default) | system pkg-config first, bundled archive if the dev packages are missing | **bundled archive first**; only if both routes fail does it fall back to brew, with a warning | bundled (import libs in-repo + runtime DLLs staged in `vendor/win/bin`) |
| `system` | system only; missing dev packages are an error | brew only; not found is an error | unsupported — Windows has no system ffmpeg |
| `vendor` | bundled archive only | bundled archive only | same as `auto` |

Why system libraries are not the default:

- Homebrew's ffmpeg writes absolute `/opt/homebrew/Cellar/...` paths into each dylib's install name, so the artefact breaks on any other machine; its version and build options are also outside our control. The bundled dylibs are `@rpath`-only and travel with the app.
- Windows has no system ffmpeg to lean on.
- Linux is the opposite: distribution repositories carry it, deb / rpm can just declare the dependency, and the system copy saves tens of MB.

Release forms:

- **Linux**: deb / rpm declare `libavformat` / `libavcodec` / `libswscale` / `libswresample` / `libavutil` as runtime dependencies; for environments without a package manager (AppImage, a self-contained tarball) build with `NATIVE_GUI_FFMPEG_DEP=vendor` — the rpath already includes `$ORIGIN` and `$ORIGIN/lib`, so copying the exe together with `lib/` just works.
- **macOS / Windows**: bundling is **mandatory**. Release builds use `auto` or `vendor`, never `system`.
- Never put "the user has a package manager" into the prerequisites — treat it as a Linux-only optimisation.

Each prebuild ends with one summary block; read it first when something goes wrong:

```text
[ffmpeg prebuild]
policy
  - dep: auto
  - host: macos
  - route: vendor
  - runtime dir: …/modules/ffmpeg-mbt/vendor/mac/lib
```

`runtime dir` is the directory packaging should collect; `system libs` means this mode has no bundled libraries. `gui-media`'s audio backend is header-only and compiled into the exe, so its line is always `runtime dir: none (miniaudio is compiled in)`.

### Windows runtime FFmpeg DLLs (prerequisite for audio / video)

On Windows, `ffmpeg-mbt` is linked by prebuild against the `vendor/*.lib` import libraries, so the produced exe depends at load time on five DLLs: `avcodec-63` / `avformat-63` / `avutil-61` / `swscale-10` / `swresample-7` (`avdevice-63` / `avfilter-12` are version-locked companions; the full list is quoted as seven).

- **Missing DLLs no longer crash at startup**: those five are delay-loaded, and the build bakes the absolute path of `vendor/win/bin` into the exe — on first call `ffmpeg_supported()` resolves them in the order "exe directory / PATH → build-time directory" (`src/ffmpeg_win_dll.c`, `/DELAYLOAD`). If none is found, the media backend reports unavailable and the window still opens.
- **No DLL juggling during development**: the `ffmpeg-windows-…zip` download in the table above exists exactly for this — it is unpacked into `modules/ffmpeg-mbt/vendor/win/bin` (not committed), which the loader falls back to. Projects pulled in via `moon add` benefit from the same path. macOS is symmetric: `vendor/mac` by default (`NATIVE_GUI_FFMPEG_DEP=system` is what routes through brew's pkg-config); Linux: the system FFmpeg dev package (`libav*-dev`, probed via pkg-config).
- **App-local staging is only needed for release / distribution**: put the DLLs next to the exe (the loader's first search location), or let the script do it (it runs `moon build` first when the exe is missing; `--run` launches afterwards):

```sh
python scripts/win_ffmpeg_dll.py                 # stage both audio and video
python scripts/win_ffmpeg_dll.py audio           # audio only
python scripts/win_ffmpeg_dll.py video --run     # stage, then launch
python scripts/win_ffmpeg_dll.py --dll-dir D:\ffmpeg\bin   # you already have a bin dir
python scripts/win_ffmpeg_dll.py --dry-run       # print the plan only
```

  Source order: `--dll-dir` → exe directory → prebuild location → PATH → winget → scoop → old cache; re-run once after `moon clean` (DLLs follow the exe directory).
- **Manual sourcing**: `winget install BtbN.FFmpeg.LGPL.Shared.9.0` — same provenance as the `vendor/` import libraries (BtbN / LGPL / **shared** / 9.0). ⚠️ Don't use `Gyan.FFmpeg`: those are static builds (`bin/` holds three exe files and zero DLLs — nothing to borrow); BtbN's `*.GPL` static branches are the same. Look for **Shared**; package managers only place files somewhere, they don't make DLLs findable — it is still app-local or PATH.
- Bundling and version-string obligations when shipping prebuilt binaries: [THIRD-PARTY-NOTICES.md](/THIRD-PARTY-NOTICES.md).

## 11. Adding an example module

Dependency isolation is per module, not per package: the imports in `moon.mod` decide a module's whole dependency closure, and `moon.pkg` can only pick packages already resolved there. So "one example must not drag in the others" requires **one module per example** — packing several examples into one `moon.mod` re-couples them. To add one:

1. Create `examples/<name>/` with `main.mbt` + `moon.pkg`, and its **own** `moon.mod`:
   `name = "NoahLiu/native-gui-examples-<name>"`, importing only the modules this example really uses.
2. Append `examples/<name>` to `members` in `moon.work`.
3. Name it explicitly in CI if it needs to build or smoke-test; never replace that with a single `moon build` over the whole workspace (a failure then tells you nothing about who broke it).
4. Artifacts follow the module name: `_build/native/<mode>/build/NoahLiu/native-gui-examples-<name>/native-gui-examples-<name>.exe`
   (`scripts/make_app.sh` and `release-bin.yml` depend on this layout).

Demo assets live in each example's own `examples/<name>/assets/` (not a module — don't put code there; the old shared `examples/assets/` has been split into the examples).

## 12. The three-tier testing split

Testing splits into three tiers by "who runs it, what it verifies"; none of them replaces the others:

| Tier | Covers | Who runs it |
|---|---|---|
| Headless assertions | the whole `moon test` suite — logic and numeric checks, green with no display service | CI and contributors on bare machines |
| Platform smoke | hello survival, editor and mng scenarios — does the real-window path work | CI's xvfb steps |
| Human checklist on real machines | visuals, IME, screen readers, tray notifications reaching the system — does it look right | users, following the test documents |

- Headless: running tests or rendering without opening a real graphical window, on machines with no display service.
- xvfb: Linux's virtual X display service; it fakes a screen in memory so real-window tests can run.
- The one-line rule: headless = `moon test` green with no display service; xvfb stays for real-window smoke only; the human checklist does not change.
- Machines missing the Linux development packages land in the headless tier too: prebuild degrades to placeholder stubs, rendering goes pure-raster and text measurement to the built-in estimator, and tests still run. CI's Linux bare tier locks this path in.
- Built-in estimator: a pure MoonBit fallback that estimates text sizes from a per-character width table when the text backend is unavailable — it can measure but cannot draw glyphs.

## 13. Related

- Platform adaptation pitfalls and verification: [experience/adaptation/](https://github.com/lb091188/moonbit-native-gui/tree/master/experience/adaptation/)
- Write code from zero: [Getting started](tutorial.md)
- See results without writing code: [Run the prebuilt packages](experience.md)
- Components and API: [Components overview](../components/index.md)
