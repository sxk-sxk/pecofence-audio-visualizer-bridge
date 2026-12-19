Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
scriptPath = fso.BuildPath(dir, "audio-bridge.ps1")

If Not fso.FileExists(scriptPath) Then
  MsgBox "File 'audio-bridge.ps1' was not found next to start-bridge.vbs." & vbCrLf & vbCrLf & _
         "Please download the full repository (Code -> Download ZIP) and extract all files into one folder.", _
         vbExclamation, "Audio Visualizer Bridge"
  WScript.Quit 1
End If

cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & scriptPath & """"
shell.Run cmd, 0, False
