Option Explicit

Dim shell, fileSystem, baseFolder, command
Set shell = CreateObject("WScript.Shell")
Set fileSystem = CreateObject("Scripting.FileSystemObject")

baseFolder = fileSystem.GetParentFolderName(WScript.ScriptFullName)
command = "powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & baseFolder & "\SB_TBW_Tracker.ps1"""

shell.Run command, 0, False
