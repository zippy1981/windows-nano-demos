' expect 0|C:\Windows~value~-1~text~42~-1
Dim shell, network
Set shell = CreateObject("WScript.Shell")
WScript.Echo shell.ExpandEnvironmentStrings("%SystemRoot%")
shell.Environment("PROCESS")("CSCRIPT_TEST") = "value"
WScript.Echo shell.Environment("PROCESS")("CSCRIPT_TEST")
WScript.Echo Len(shell.CurrentDirectory) > 0

shell.RegWrite "HKCU\Software\CscriptTest\Text", "text"
shell.RegWrite "HKCU\Software\CscriptTest\Number", 42, "REG_DWORD"
WScript.Echo shell.RegRead("HKCU\Software\CscriptTest\Text")
WScript.Echo shell.RegRead("HKCU\Software\CscriptTest\Number")

Set network = CreateObject("WScript.Network")
WScript.Echo Len(network.ComputerName) > 0
