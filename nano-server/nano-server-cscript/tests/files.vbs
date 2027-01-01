' expect 0|-1~line1~line2~2~x.txt~0~2 keys a,b
Dim fso, file, folder, d
Set fso = CreateObject("Scripting.FileSystemObject")
folder = fso.BuildPath(fso.GetSpecialFolder(2), "cscript-test")
If fso.FolderExists(folder) Then fso.DeleteFolder folder
fso.CreateFolder folder

Set file = fso.CreateTextFile(folder & "\x.txt", True)
file.WriteLine "line1"
file.WriteLine "line2"
file.Close
fso.CopyFile folder & "\x.txt", folder & "\y.txt"
WScript.Echo fso.FileExists(folder & "\y.txt")

Set file = fso.OpenTextFile(folder & "\y.txt", 1)
Do Until file.AtEndOfStream
    WScript.Echo file.ReadLine
Loop
file.Close

WScript.Echo fso.GetFolder(folder).Files.Count
WScript.Echo fso.GetFileName(folder & "\x.txt")
fso.DeleteFile folder & "\x.txt"
fso.DeleteFile folder & "\y.txt"
fso.DeleteFolder folder
WScript.Echo fso.FolderExists(folder)

Set d = CreateObject("Scripting.Dictionary")
d.Add "a", 1
d("b") = 2
WScript.Echo d.Count & " keys " & Join(d.Keys, ",")
