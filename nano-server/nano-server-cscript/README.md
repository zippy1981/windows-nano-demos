# windows-nano-cscript

`cscript.exe` with VBScript and JScript on Nano Server, which has no Windows Script Host of its own. The programs come from [Wine](https://www.winehq.org/) and run as ordinary Windows programs. This is not Microsoft's script host, and the Wine project doesn't make or support it.

## Use

The arguments go to `cscript.exe //nologo`:

```cmd
docker run --rm -v C:\scripts:C:\scripts windows-nano-cscript:2025 C:\scripts\report.vbs one "two words" /name:value
```

Use `docker run -i` if the script reads `WScript.StdIn`. `cscript.exe` is also on the `PATH`.

## What works

`smoke-test.ps1` runs the scripts in `tests/`. The same scripts give the same output with Microsoft's `cscript` on Server Core. They cover:

- **The language:** classes, error handling, regular expressions, `Execute`, and JScript.
- **`WScript`:** arguments (also `Named` and `Unnamed`), standard input, output and error, `Echo`, `Sleep`, `Quit`.
- **`Scripting.FileSystemObject`, `Scripting.Dictionary`:** files, folders and text streams.
- **`WScript.Shell`:** `Run`, `Exec`, environment variables, reading and writing the registry.
- **`WScript.Network`:** the computer's name.

## What doesn't

- **`.wsf` files, `//e:` and `//job:`.** Use a `.vbs` or `.js` file.
- **Anything with a window:** `MsgBox`, `InputBox`, `Popup`, `SendKeys`, `AppActivate` and `wscript.exe`.
- **`GetObject`, `WScript.ConnectObject`,** and so `winmgmts:` scripts.
- **`CreateObject` for classes that Nano Server lacks,** such as `ADODB.Connection` or `MSXML2.XMLHTTP`.
- **`Run` with a document or a web address.** It only starts programs.
- **Some less common members,** such as `RegDelete`, `Environment.Count`, `TextStream.Line`, `Folder.Size`, `File.Copy` and `FileSystemObject.GetDrive`. (`FileSystemObject.CopyFile` works.)

A missing member raises a runtime error. Run with `-e WINEDEBUG=fixme+all,err+all` to see what Wine didn't implement.

Like Microsoft's version, `cscript` exits with 0 after an unhandled runtime error. Call `WScript.Quit` with a code when a build depends on it.

## Build

```cmd
build.cmd
```

Set `WINDOWS_VERSION` to 2019, 2022 or 2025, and `BASE_IMAGE` to override the base image. The package comes from a release of this repository, built by [tools/wine-script-host](../../tools/wine-script-host/README.md).

## License

Wine is LGPL-2.1-or-later. `C:\wine-script-host` holds the licence, the address of the source and the patches.
