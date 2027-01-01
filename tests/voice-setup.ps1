# Synthetic files only. Load the stock-file function without starting a download.
param([Parameter(Mandatory)][string]$Scratch)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../plugins-source/lfr_voice/get-voices.ps1')
$work = (Get-Item -LiteralPath $Scratch -ErrorAction Stop).FullName
$testRoot = Get-LfrVoiceDirectory $work ('verify-stock-' + [guid]::NewGuid().ToString('N'))
$stock = @('supertonic/voice.bin', 'supertonic/README.md', 'kokoro/voices.bin', 'kokoro/tokens.txt', 'kokoro/model.onnx','onnxruntime.dll','sherpa-onnx-c-api.dll', 'done.txt')
$personal = @('reference/p5.wav','reference/p5.consent.txt','reference/s0.wav','pocket/encoder.onnx','custom-voice.bin','supertonic/notes.txt')
foreach($mode in @('fresh','repair','missing','conflict','traversal')) {
    $fixture=Get-LfrVoiceDirectory $testRoot ("sample case " + $mode)
    $stage=Get-LfrVoiceDirectory $fixture 'model-new'
    foreach($file in $stock) {
        if ($mode -eq 'missing' -and $file -eq 'done.txt') {continue}
        $output=Join-Path $stage $file
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($output))
        [IO.File]::WriteAllText($output,"stock-$file")
    }
    [IO.File]::WriteAllText((Join-Path $stage 'private-file.txt'),'arbitrary')
    if($mode -ne 'fresh') {
        $model=Get-LfrVoiceDirectory $fixture 'model'
        foreach($file in $personal + @('onnxruntime.dll')) {
            $output=Join-Path $model $file
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($output))
            [IO.File]::WriteAllText($output,"existing-$file")
        }
        if ($mode -eq 'conflict') { [void][IO.Directory]::CreateDirectory((Join-Path $model 'sherpa-onnx-c-api.dll')) }
    }
    $rejected=$false
    try {
        $files = if ($mode -eq 'traversal') { '../reference/p5.wav' } else { 'voice.bin' }
        Complete-LfrStockVoices $fixture @($files)
    } catch {
        if ($mode -in @('repair','fresh')) {throw}
        $rejected = $true
    }
    $model=Join-Path $fixture 'model'
    if ($rejected -ne ($mode -notin @('repair','fresh'))) {throw "unexpected acceptance $mode"}
    if($mode -ne 'fresh') {
        foreach ($file in $personal) {
            if ([IO.File]::ReadAllText((Join-Path $model $file)) -ne "existing-$file") {throw "lost $file"}
        }
    }
    if (Test-Path -LiteralPath (Join-Path $model 'private-file.txt')) {throw 'unverified file moved'}
    if ($rejected) {
        if ((Test-Path -LiteralPath (Join-Path $model 'done.txt')) -or [IO.File]::ReadAllText((Join-Path $model 'onnxruntime.dll')) -ne 'existing-onnxruntime.dll') {throw "bad preflight $mode"}
    } else {
        foreach($file in $stock) {
            if([IO.File]::ReadAllText((Join-Path $model $file)) -ne "stock-$file") {throw "missing $file"}
        }
    }
    Write-Output "passed $mode"
}
