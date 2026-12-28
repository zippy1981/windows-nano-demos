' expect 0|typed~True~a|c~x~tail~[2]~Status 1~missing raises an error~removed []
Dim shell, child, fso, file, path, line, text
' Standard input until its end
Do Until WScript.StdIn.AtEndOfStream
    WScript.Echo WScript.StdIn.ReadLine
Loop
WScript.Echo CStr(WScript.StdIn.AtEndOfStream)

' SkipLine and Skip in a file
Set fso = CreateObject("Scripting.FileSystemObject")
path = fso.BuildPath(fso.GetSpecialFolder(2), "streams-test.txt")
Set file = fso.CreateTextFile(path, True)
file.WriteLine "a"
file.WriteLine "b"
file.Write "zzc"
file.Close
Set file = fso.OpenTextFile(path)
line = file.ReadLine
file.SkipLine
file.Skip 2
WScript.Echo line & "|" & file.ReadAll
file.Close
fso.DeleteFile path

' Writing to a child's input, and reading more than one buffer of its output
Set shell = CreateObject("WScript.Shell")
Set child = shell.Exec("cmd /v:on /c ""set /p v=& echo !v!& (for /l %i in (1,1,200) do @echo 0123456789)& echo tail""")
child.StdIn.WriteLine "x"
child.StdIn.Close
WScript.Echo child.StdOut.ReadLine
text = child.StdOut.ReadAll
WScript.Echo Split(text, vbCrLf)(200)
WScript.Echo "[" & Len(Split(text, vbCrLf)(0)) \ 5 & "]"
Do While child.Status = 0
    WScript.Sleep 20
Loop
WScript.Echo "Status " & child.Status

On Error Resume Next
shell.Run "no-such-program.exe", 0, True
If Err.Number <> 0 Then WScript.Echo "missing raises an error"
On Error GoTo 0

shell.Environment("PROCESS")("CSCRIPT_GONE") = "x"
shell.Environment("PROCESS").Remove "CSCRIPT_GONE"
WScript.Echo "removed [" & shell.Environment("PROCESS")("CSCRIPT_GONE") & "]"
