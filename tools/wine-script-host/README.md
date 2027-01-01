# Wine's script host for Nano Server

Builds `cscript.exe`, VBScript, JScript and the scripting COM classes from [Wine](https://gitlab.winehq.org/wine/wine) 12.0-rc3 as x64 Windows programs, for the [windows-nano-cscript](../../nano-server/nano-server-cscript/README.md) image. It takes about seven minutes on Linux or in WSL, with Docker:

```bash
./build.sh ~/wine-script-host-out
```

The result, `wine-script-host.tar.gz`, is under 1 MB. It includes the licence, the patches and the address of the source.

## Patches

| Patch | Why |
| --- | --- |
| 0001 | Nano Server has no single-threaded COM apartments. `CoInitialize` fails, and so does creating a class registered as `Apartment`. |
| 0002 | Pipes could only be written to, not read. Files lacked `Skip`, `SkipLine` and `AtEndOfLine`. |
| 0003 | `WScript.StdIn`, `StdOut` and `StdErr` were not implemented. |
| 0004 | `Exec` didn't pass its pipes to the child on real Windows. `Run` needs `ShellExecuteEx`, which doesn't work on Nano Server. `ExitCode` and changing environment variables were not implemented. |
| 0005 | `Arguments.Named`, `Arguments.Unnamed` and `For Each` over arguments were missing. |
| 0006 | `cscript.exe` loaded its type library from `wscript.exe`, so it needed that file next to it. |

**Don't send these patches to Wine.** An AI assistant wrote them, and [Wine doesn't accept such code](https://list.winehq.org/archives/list/wine-devel@list.winehq.org/message/CIE76MYJHVOXOT3USS36AU6NHJDXKATE).

## Publish a new package

1. Change the version and SHA-256 in `build-inside.sh`, or the patches, and run `build.sh`.
2. Attach `wine-script-host.tar.gz` to a new release named `wine-script-host-<Wine version>-<number>`.
3. Set `SCRIPT_HOST_RELEASE` and `SCRIPT_HOST_SHA256` in the image's Dockerfile, and run its smoke test.
