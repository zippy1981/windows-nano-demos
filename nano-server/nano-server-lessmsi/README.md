# lessmsi on Nano Server

[lessmsi](https://github.com/activescott/lessmsi) extracts the files of an MSI package without installing it. This image has its command line, on the `PATH` as `lessmsi`.

Upstream lessmsi needs 32-bit .NET Framework, which Nano Server doesn't have. The image builds a [.NET 10 port](https://github.com/zippy1981/lessmsi/pull/3) from a pinned commit, with the .NET runtime included. It is published as `zippy1981/windows-nano-lessmsi`.

Differences from upstream: there is no GUI, and Quantum-compressed cabinets aren't supported.

## Building

```cmd
build.cmd
```

Set `WINDOWS_VERSION` to `2019` or `2022` for the older versions. The default is `2025`.

## Running

Copy an MSI into a container, extract it, and copy the files out. The trailing backslash on the output folder is required: without it, lessmsi reads the argument as the name of a file to extract.

```pwsh
docker create --name extract windows-nano-lessmsi:2025 "lessmsi x C:\Users\ContainerUser\app.msi C:\x\"
docker cp app.msi "extract:C:\Users\ContainerUser\app.msi"
docker start -a extract
docker cp "extract:C:\x" .
docker rm extract
```

`lessmsi v <msi>` prints a package's version, and `lessmsi l -t File <msi>` lists a table.

## Testing

[`smoke-test.ps1`](smoke-test.ps1) extracts the MSI of PowerShell, Go, Node.js, Pandoc, Rust, Win32-OpenSSH, MySQL and Far Manager, and checks that each one yields its main program. The versions come from the Dockerfiles of those images, and PowerShell's from the PowerShell base image. It downloads the MSIs, so it needs network access.

Not tested, because their releases have no MSI: PHP, Composer, Git, Helix, GNU nano, Microsoft Edit, llvm-mingw, rustup, Caddy, antiword and the SQLite ODBC driver.
