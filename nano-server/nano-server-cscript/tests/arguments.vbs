' expect 0|one,two words,/k:v~one,two words~k~2~1~v~-1~0~Empty~two words
Function List(items)
    Dim item
    For Each item In items
        If List <> "" Then List = List & ","
        List = List & item
    Next
End Function

WScript.Echo List(WScript.Arguments)
WScript.Echo List(WScript.Arguments.Unnamed)
WScript.Echo List(WScript.Arguments.Named)
WScript.Echo WScript.Arguments.Unnamed.Count
WScript.Echo WScript.Arguments.Named.Length
WScript.Echo WScript.Arguments.Named("K")
WScript.Echo WScript.Arguments.Named.Exists("k")
WScript.Echo WScript.Arguments.Named.Exists("no")
WScript.Echo TypeName(WScript.Arguments.Named("no"))
WScript.Echo WScript.Arguments.Unnamed(1)
