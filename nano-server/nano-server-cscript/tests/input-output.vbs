' expect 7|abc~got typed~2 one/two words/v~-1
' arguments: one "two words" /k:v
Dim start
WScript.StdOut.Write "ab"
WScript.StdOut.WriteLine "c"
WScript.Echo "got " & WScript.StdIn.ReadLine
WScript.Echo WScript.Arguments.Unnamed.Count & " " & WScript.Arguments(0) & "/" & WScript.Arguments(1) & "/" & WScript.Arguments.Named("k")
start = Timer
WScript.Sleep 300
WScript.Echo Timer - start >= 0.25
WScript.Quit 7
WScript.Echo "not reached"
