' expect 0|6~caught 11~ab-CD~3~2~2 matches~X1 X2~31
Class Doubler
    Public Value
    Public Function Result()
        Result = Value * 2
    End Function
End Class

Dim o, z, n, i, r
Set o = New Doubler
o.Value = 3
WScript.Echo o.Result()

On Error Resume Next
z = 1 / 0
WScript.Echo "caught " & Err.Number
On Error GoTo 0

WScript.Echo Join(Array(LCase("AB"), UCase("cd")), "-")

n = 0
For Each i In Split("a,b,c", ",")
    n = n + 1
Next
WScript.Echo n

ExecuteGlobal "Function G() : G = 2 : End Function"
WScript.Echo G()

Set r = New RegExp
r.Pattern = "a(\d)"
r.Global = True
WScript.Echo r.Execute("a1 a2").Count & " matches"
WScript.Echo r.Replace("a1 a2", "X$1")
WScript.Echo DateDiff("d", #12/1/2026#, #1/1/2027#)
