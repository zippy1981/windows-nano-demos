' expect 0|from child~3
Dim child
Set child = CreateObject("WScript.Shell").Exec("cmd /c echo from child& exit 3")
WScript.Echo child.StdOut.ReadLine
Do While child.Status = 0
    WScript.Sleep 50
Loop
WScript.Echo child.ExitCode
