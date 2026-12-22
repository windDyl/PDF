$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
python -m pip install -r requirements.txt
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
python languages.py
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
python -m unittest -v test_document
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
python -c "from PIL import Image; Image.open('AppIcon.png').save('AppIcon.ico', sizes=[(256,256),(128,128),(64,64),(32,32),(16,16)])"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
python -m PyInstaller --clean --noconfirm --onefile --windowed --name PDFStudio --icon AppIcon.ico --collect-all pymupdf --add-data "tessdata:tessdata" --add-data "AppIcon.png:." studio.py
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$report = Join-Path $PSScriptRoot "dist/self-test.txt"
$process = Start-Process -FilePath "$PSScriptRoot/dist/PDFStudio.exe" -ArgumentList @("--self-test", ('"' + $report + '"')) -Wait -PassThru
if ($process.ExitCode -ne 0 -or -not (Test-Path $report) -or -not (Get-Content $report -Raw).StartsWith("PASS")) {
    if (Test-Path $report) { Get-Content $report }
    throw "Windows executable smoke test failed"
}
Get-Content $report
Write-Host "Executable: $PSScriptRoot\dist\PDFStudio.exe"
