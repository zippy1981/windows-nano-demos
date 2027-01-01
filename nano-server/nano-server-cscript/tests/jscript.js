// expect 0|3~dictionary 1
WScript.Echo([1, 2, 3].length);
var d = new ActiveXObject("Scripting.Dictionary");
d.Add("k", 1);
WScript.Echo("dictionary " + d.Count);
