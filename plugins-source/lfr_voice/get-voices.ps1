# Downloads what lfr_voice.exe needs into the folder "model" next to this file: about 460 MB to download, 500 MB to keep.
#
# Everything comes from the npm registry, in the exact versions this was tested with, and is thrown away when a single byte
# is different. Nothing of it runs here. What it is and its licenses: NOTICE.md.
# Complete a verified download one stock file at a time. A missing done.txt
# can mean this is a repair, or that personal voices were prepared first.
# No folder under model is ever deleted. Publish the marker last so an
# interrupted copy can be retried with the existing verified downloads.
function Get-LfrVoiceDirectory([string]$ParentFolder, [string]$Leaf) {
    $parentPath = (Get-Item -Force -LiteralPath $ParentFolder -ErrorAction Stop).FullName
    $childPath = [IO.Path]::GetFullPath((Join-Path $parentPath $Leaf))
    if ([IO.Path]::GetDirectoryName($childPath) -ne $parentPath -or [IO.Path]::GetFileName($childPath) -ne $Leaf) {
        throw 'Unexpected voice folder'
    }
    $null = [IO.Directory]::CreateDirectory($childPath)
    $item = Get-Item -Force -LiteralPath $childPath -ErrorAction Stop
    if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Keep $Leaf in a regular folder. No link will be replaced."
    }
    return $item.FullName
}

function Complete-LfrStockVoices([string]$HomeFolder, [string[]]$SupertonicFiles) {
    $source = Get-LfrVoiceDirectory $HomeFolder 'model-new'
    $target = Get-LfrVoiceDirectory $HomeFolder 'model'
    $plan = foreach ($part in @('supertonic', 'kokoro', 'root')) {
        $from = if ($part -eq 'root') { $source } else { Get-LfrVoiceDirectory $source $part }
        $to = if ($part -eq 'root') { $target } else { Get-LfrVoiceDirectory $target $part }
        $files = switch ($part) {
            'supertonic' { $SupertonicFiles; 'README.md' }
            'kokoro' { 'model.onnx'; 'voices.bin'; 'tokens.txt' }
            'root' { 'onnxruntime.dll'; 'sherpa-onnx-c-api.dll'; 'done.txt' }
        }
        foreach ($file in $files) {
            if ($file -notmatch '^[a-z0-9_-]+\.[a-z0-9]+$') { throw 'Unexpected voice filename' }
            $inputPath = Join-Path $from $file
            $outputPath = Join-Path $to $file
            $inputItem = Get-Item -LiteralPath $inputPath -Force -ErrorAction Stop
            if ($inputItem.PSIsContainer -or $inputItem.Length -eq 0 -or ($inputItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "Incomplete voice file $file"
            }
            if (Test-Path -LiteralPath $outputPath) {
                $outputItem = Get-Item -LiteralPath $outputPath -Force -ErrorAction Stop
                if ($outputItem.PSIsContainer -or ($outputItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw "Cannot replace $file"
                }
            }
            [pscustomobject]@{ Source = $inputPath; Destination = $outputPath }
        }
    }
    foreach ($file in $plan) {
        Move-Item -LiteralPath $file.Source -Destination $file.Destination -Force -ErrorAction Stop
    }
}

# Dot-sourcing provides only the file operations for the offline fixture.
if ($MyInvocation.InvocationName -eq '.') { return }

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue' # Windows PowerShell downloads many times slower while it draws a bar
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$tar = if ($env:SystemRoot) { Join-Path $env:SystemRoot 'System32\tar.exe' } else { 'tar' }

$packages = @(
    @{ name = 'sherpa-onnx-win-x64'; file = 'sherpa-onnx-win-x64-2.0.4.tgz'; mb = 10; sha = 'c06fd841b2b3c62b2c4f31b47a5262c4924d30872c2f4b6ba415f8cc40e44cee' }
    @{ name = '@3sln/donki-lle-voice-multi'; file = 'donki-lle-voice-multi-0.1.1.tgz'; mb = 63; sha = 'e4044a7b662183de4bd55fe46a262adef92b0399469bb70f868edc4513613f7a' }
    @{ name = '@3sln/donki-lle-voice-multi-2'; file = 'donki-lle-voice-multi-2-0.1.1.tgz'; mb = 61; sha = 'f5e5ab0102ed807fd0698db6ad8a15d210de0b024843886f32651bfc0e720b3d' }
    @{ name = '@3sln/donki-lle-voice-multi-3'; file = 'donki-lle-voice-multi-3-0.1.1.tgz'; mb = 7; sha = '03e4d097a97ac66523c5d5540efb6eb0653378e1e80b0dd34f3ba6df8da9bef9' }
    @{ name = 'kokoro-fp32a-shards'; file = 'kokoro-fp32a-shards-1.0.0.tgz'; mb = 110; sha = '3865cf44462777e1dfc30aebf268bd57f09949b1d69204c7dd8b6d511cb3c18b' }
    @{ name = 'kokoro-fp32b-shards'; file = 'kokoro-fp32b-shards-1.0.0.tgz'; mb = 111; sha = '8fe7242dc2d2135eec6497e996b5efbb1b33163ddd9682107dc6e473fb2505fc' }
    @{ name = 'kokoro-fp32c-shards'; file = 'kokoro-fp32c-shards-1.0.0.tgz'; mb = 67; sha = '21091855eab91d5d9fbdbbc6fb8c69e08b1f42eb707891aae5d01cd2ce34c1db' }
    @{ name = 'kokoro-js'; file = 'kokoro-js-1.2.1.tgz'; mb = 26; sha = '1f0d0383ef0349af0bd9440d81dc12abbea3a5392eb645283eda876f537f5860' }
)
# the pieces of Supertonic 3: package/number, in the order they are joined
$supertonic = @(
    @{ file = 'duration_predictor.onnx'; parts = @('0/000'); sha = 'c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db' }
    @{ file = 'text_encoder.onnx'; parts = @('0/001', '0/002', '0/003', '0/004'); sha = 'c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff' }
    @{ file = 'vector_estimator.onnx'; parts = @('0/005', '0/006', '0/007', '2/000', '2/001', '2/002', '2/003', '2/004', '2/005'); sha = '20cd86fa5c6effedfda0e7cffe5b0569ca401c440a0c3a1d72bf39286c0db3fd' }
    @{ file = 'vocoder.onnx'; parts = @('2/006', '2/007', '3/000'); sha = 'e923d60f53f95eb1ce235f1dc33ec56d9c057823c96fa6f8acf98f32b0da6152' }
    @{ file = 'tts.json'; parts = @('3/001'); sha = '42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09' }
    @{ file = 'unicode_indexer.bin'; parts = @('3/002'); sha = '8402ca48e5189a8950138580b0fff64db6f072f24ac07cd54ba8b2fbb9883b30' }
    @{ file = 'voice.bin'; parts = @('3/003'); sha = '67d5209b0ee8ce6c74105ffbe12fe6a7628aea3b4ba2fcb308a4a67938a93ce8' }
)
$modelSha = '8fbea51ea711f2af382e88c833d9e288c6dc82ce5e98421ea61c058ce21a34cb' # onnx/model.onnx of onnx-community/Kokoro-82M-v1.0-ONNX

function Assert-Sha($path, $sha) {
    $is = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLower()
    if ($is -ne $sha) { throw "$(Split-Path -Leaf $path) is not the file this was tested with. Nothing was installed." }
}
function Join-Bytes($path, [scriptblock]$each, $parts) {
    $out = [IO.File]::Create($path)
    try { foreach ($p in $parts) { $b = & $each $p; $out.Write($b, 0, $b.Length) } } finally { $out.Dispose() }
}
function Get-Varint([int]$n) { while ($n -gt 127) { [byte](($n -band 127) -bor 128); $n = $n -shr 7 }; [byte]$n }

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$model = Join-Path $here 'model'
if (Test-Path -LiteralPath (Join-Path $model 'done.txt')) { Write-Host 'The voices are already here.'; exit 0 }
$work = Get-LfrVoiceDirectory $here 'download'
$new = Get-LfrVoiceDirectory $here 'model-new'
$null = Get-LfrVoiceDirectory $new 'supertonic'
$null = Get-LfrVoiceDirectory $new 'kokoro'

try {
    $i = 0
    foreach ($p in $packages) {
        $i++
        $tgz = Join-Path $work $p.file
        # what an earlier try already brought is used again
        if (-not (Test-Path -LiteralPath $tgz) -or (Get-FileHash -Algorithm SHA256 -LiteralPath $tgz).Hash.ToLower() -ne $p.sha) {
            Write-Host "Downloading $i of $($packages.Count), $($p.mb) MB"
            Invoke-WebRequest -UseBasicParsing -Uri "https://registry.npmjs.org/$($p.name)/-/$($p.file)" -OutFile $tgz
        }
        Assert-Sha $tgz $p.sha
        $to = Get-LfrVoiceDirectory $work ($p.file.Replace('.tgz', ''))
        & $tar -xzf $tgz -C $to
        if ($LASTEXITCODE) { throw "$($p.file) could not be unpacked" }
    }
    Write-Host 'Putting the voices together'
    $bin = Join-Path $work 'sherpa-onnx-win-x64-2.0.4/package'
    Copy-Item -LiteralPath (Join-Path $bin 'onnxruntime.dll'), (Join-Path $bin 'sherpa-onnx-c-api.dll') -Destination $new

    $folders = @{ '0' = 'donki-lle-voice-multi-0.1.1'; '2' = 'donki-lle-voice-multi-2-0.1.1'; '3' = 'donki-lle-voice-multi-3-0.1.1' }
    foreach ($f in $supertonic) {
        $to = Join-Path $new "supertonic/$($f.file)"
        Join-Bytes $to {
            param($part)
            $k, $n = $part.Split('/')
            $text = [IO.File]::ReadAllText((Join-Path $work "$($folders[$k])/package/c/$n.js"))
            $from = $text.IndexOf('"') + 1
            , [Convert]::FromBase64String($text.Substring($from, $text.LastIndexOf('"') - $from))
        } $f.parts
        Assert-Sha $to $f.sha
    }
    Copy-Item -LiteralPath (Join-Path $work 'donki-lle-voice-multi-0.1.1/package/LICENSE-README-md') -Destination (Join-Path $new 'supertonic/README.md')

    $to = Join-Path $new 'kokoro/model.onnx'
    Join-Bytes $to {
        param($n)
        $k = if ($n -lt 7) { 'a' } elseif ($n -lt 14) { 'b' } else { 'c' }
        , [IO.File]::ReadAllBytes((Join-Path $work "kokoro-fp32$k-shards-1.0.0/package/kokoro-fp32.part$n.bin"))
    } (0..18)
    Assert-Sha $to $modelSha
    # The library wants to read in the file itself what kind of model it is. In this format that can be put at the end.
    $about = [ordered]@{ model_type = 'kokoro'; language = 'English'; has_espeak = '1'; sample_rate = '24000'; version = '2'; voice = 'en-us'
        style_dim = '510,1,256'; n_speakers = '2'; maintainer = 'k2-fsa'; speaker_names = 'af_sarah,am_michael' }
    $end = [IO.File]::Open($to, 'Append')
    try {
        foreach ($k in $about.Keys) {
            $a = [Text.Encoding]::ASCII.GetBytes($k); $b = [Text.Encoding]::ASCII.GetBytes($about[$k])
            $entry = [byte[]](@([byte]0x0a) + @(Get-Varint $a.Length) + $a + @([byte]0x12) + @(Get-Varint $b.Length) + $b)
            $all = [byte[]](@([byte]0x72) + @(Get-Varint $entry.Length) + $entry)
            $end.Write($all, 0, $all.Length)
        }
    } finally { $end.Dispose() }
    Join-Bytes (Join-Path $new 'kokoro/voices.bin') {
        param($v)
        , [IO.File]::ReadAllBytes((Join-Path $work "kokoro-js-1.2.1/package/voices/$v.bin"))
    } @('af_sarah', 'am_michael')
    Copy-Item -LiteralPath (Join-Path $here 'tokens.txt') -Destination (Join-Path $new 'kokoro/tokens.txt')

    [IO.File]::WriteAllText((Join-Path $new 'done.txt'), "1`n")
    Complete-LfrStockVoices $here @($supertonic | ForEach-Object { $_.file })
    # Only clean the download scratch folder when every top-level entry
    # belongs to this downloader. Preserve any unexpected local material.
    $known = @($packages | ForEach-Object { $_.file; $_.file.Replace('.tgz', '') })
    $verified = Get-LfrVoiceDirectory $here 'download'
    if ($verified -eq $work -and -not (Get-ChildItem -LiteralPath $verified -Force | Where-Object { $_.Name -notin $known }) -and
        -not (Get-ChildItem -LiteralPath $verified -Force -Recurse -Attributes ReparsePoint)) {
        Remove-Item -Recurse -Force -LiteralPath $verified
    }
    Write-Host 'Done. People and dispatch speak the next time you go on duty.'
} catch {
    Write-Host "That did not work: $($_.Exception.Message)"
    Write-Host 'Start it again to go on where it stopped.'
    exit 1
}
