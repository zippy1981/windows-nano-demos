# lessmsi Windows container

[lessmsi](https://github.com/activescott/lessmsi) 2.12.14 extracts the files of an MSI package without installing it. This image has its command line, on the `PATH` as `lessmsi`.

**This image is based on Windows Server Core, not Nano Server.** It lives under `server-core/` and is published as `zippy1981/windows-servercore-lessmsi`.

## Building

```cmd
build.cmd
```

Set `WINDOWS_VERSION` to `2019` or `2022` for the older versions. The default is `2025`.

## Running

Copy an MSI into a container, extract it, and copy the files out. The trailing backslash on the output folder is required: without it, lessmsi reads the argument as the name of a file to extract.

```pwsh
docker create --name extract windows-servercore-lessmsi:2025 "lessmsi x C:\Users\ContainerUser\app.msi C:\x\"
docker cp app.msi "extract:C:\Users\ContainerUser\app.msi"
docker start -a extract
docker cp "extract:C:\x" .
docker rm extract
```

`lessmsi v <msi>` prints a package's version, and `lessmsi l -t File <msi>` lists a table.

## Testing

[`smoke-test.ps1`](smoke-test.ps1) extracts the MSI of PowerShell, Go, Node.js, Pandoc, Rust, Win32-OpenSSH, MySQL and Far Manager, and checks that each one yields its main program. The versions come from the Dockerfiles of those images, and PowerShell's from the PowerShell base image. It downloads the MSIs, so it needs network access.

Not tested, because their releases have no MSI: PHP, Composer, Git, Helix, GNU nano, Microsoft Edit, llvm-mingw, rustup, Caddy, antiword and the SQLite ODBC driver.

## Why not Nano Server

`lessmsi.exe` and its DLLs are 32-bit .NET Framework assemblies, with two native 32-bit DLLs (`wixcab.dll` and `mspack.dll`). Nano Server has no WoW64, so it can't run 32-bit programs, and it has no .NET Framework. lessmsi also reads MSI databases through `msi.dll`, which Nano Server doesn't ship.
