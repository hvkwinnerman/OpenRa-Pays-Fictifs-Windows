# Mise à jour du mod depuis GitHub (Windows), lancée par le bouton
# « Mettre à jour » du menu principal (ou à la main).
#   update.ps1 [pid du jeu à attendre] [dépôt owner/nom] [branche] [dossier du mod]
# Attend la fermeture du jeu, récupère la dernière version (git pull, ou
# le ZIP de GitHub pour une installation sans git), recompile, relance.
param([string]$GamePid, [string]$Repo, [string]$Branch = "main", [string]$Root)

$ErrorActionPreference = "Continue"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13 } catch { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 }

# Se relancer depuis %TEMP% pour pouvoir mettre à jour update.ps1 lui-même.
$self = $MyInvocation.MyCommand.Path
$tempSelf = Join-Path $env:TEMP "paysfictifs-update.ps1"
$isTemp = $false
try { $isTemp = $self -and ((Split-Path -Parent $self) -ieq $env:TEMP) } catch { }
if (-not $isTemp -and $self) {
	$resolved = $Root
	if (-not $resolved -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot "mod.config"))) { $resolved = $PSScriptRoot }
	try {
		Copy-Item -LiteralPath $self -Destination $tempSelf -Force
		& powershell -NoProfile -ExecutionPolicy Bypass -File $tempSelf $GamePid $Repo $Branch $resolved
		exit $LASTEXITCODE
	} catch {
		# Si la copie échoue, on continue depuis l'emplacement actuel.
	}
}

# Résoudre le dossier du mod.
$resolvedRoot = $null
if ($Root -and (Test-Path -LiteralPath (Join-Path $Root "mod.config"))) {
	$resolvedRoot = (Resolve-Path -LiteralPath $Root).Path
} elseif (Test-Path -LiteralPath (Join-Path $PSScriptRoot "mod.config")) {
	$resolvedRoot = $PSScriptRoot
} else {
	foreach ($candidate in @(
		"C:\Users\Nathan\Documents\openRa Projet Eliel\paysfictifs-travaux-main (1)\paysfictifs-travaux-main",
		"C:\Users\Nathan\Desktop\openRa Projet Eliel\paysfictifs-travaux-main (1)\paysfictifs-travaux-main",
		"C:\Users\Nathan\Documents\GitHub\OpenRa-Pays-Fictifs-Windows"
	)) {
		if (Test-Path -LiteralPath (Join-Path $candidate "mod.config")) { $resolvedRoot = $candidate; break }
	}
}

if (-not $resolvedRoot) {
	Write-Host "Échec de la mise à jour : dossier du mod introuvable."
	exit 1
}

Set-Location -LiteralPath $resolvedRoot
Start-Transcript -Path "update.log" -Append | Out-Null

$ok = "Mise à jour installée"
$result = $ok

try
{
	# Trouver git (souvent absent du PATH quand le jeu lance le script).
	$gitExe = $null
	$gitCmd = Get-Command git -ErrorAction SilentlyContinue
	if ($gitCmd) { $gitExe = $gitCmd.Source }
	if (-not $gitExe) {
		foreach ($cand in @(
			"$env:LOCALAPPDATA\GitHubDesktop\app-*\resources\app\git\cmd\git.exe",
			"$env:ProgramFiles\Git\cmd\git.exe",
			"$env:ProgramFiles(x86)\Git\cmd\git.exe"
		)) {
			$found = Get-Item $cand -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
			if ($found) { $gitExe = $found.FullName; break }
		}
	}

	if (-not $Repo)
	{
		$url = $null
		if ($gitExe -and (Test-Path ".git")) {
			$prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
			$url = (& $gitExe config --get remote.origin.url 2>$null | Select-Object -First 1)
			$ErrorActionPreference = $prev
		}
		if ($url) { $Repo = (($url -replace '.*github.com[:/]', '') -replace '\.git$', '').Trim() }
	}
	if (-not $Repo) { $Repo = "hvkwinnerman/OpenRa-Pays-Fictifs-Windows" }

	Write-Host "== Mise à jour de $Repo ($Branch)"
	Write-Host "Dossier: $resolvedRoot"

	if ($GamePid)
	{
		Write-Host "Attente de la fermeture du jeu..."
		$deadline = (Get-Date).AddSeconds(120)
		while (Get-Process -Id $GamePid -ErrorAction SilentlyContinue)
		{
			if ((Get-Date) -gt $deadline)
			{
				$result = "Échec de la mise à jour : le jeu ne s'est pas fermé, voir update.log"
				break
			}
			Start-Sleep -Seconds 1
		}
	}

	if (-not $env:DOTNET_ROLL_FORWARD) { $env:DOTNET_ROLL_FORWARD = "LatestMajor" }

	if ($result -eq $ok -and (Test-Path ".git") -and $gitExe)
	{
		Write-Host "Git: $gitExe"
		# IMPORTANT (PowerShell 5.1) : les messages git sur stderr (progression, rebase auto,
		# warnings CRLF) ne doivent PAS faire échouer la mise à jour. On ne se fie qu'au code de sortie.
		$prevEAP = $ErrorActionPreference
		$ErrorActionPreference = "Continue"
		$gitOut = & $gitExe pull --ff-only --autostash origin $Branch 2>&1
		$gitExit = $LASTEXITCODE
		$ErrorActionPreference = $prevEAP
		$gitOut | ForEach-Object { Write-Host $_ }
		if ($gitExit -ne 0) { $result = "Échec de la mise à jour (git pull), voir update.log" }
	}
	elseif ($result -eq $ok -and $Repo)
	{
		$tmp = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid())
		New-Item -ItemType Directory $tmp | Out-Null
		try
		{
			$headers = @{ "Accept" = "application/vnd.github.sha"; "User-Agent" = "OpenRA-mod-updater" }

			$shaUrl = "https://api.github.com/repos/$Repo/commits/$Branch"
			$shaResponse = Invoke-WebRequest -UseBasicParsing -Headers $headers $shaUrl
			if ($shaResponse.Content -is [byte[]])
				{ $sha = [Text.Encoding]::UTF8.GetString($shaResponse.Content).Trim() }
			else
				{ $sha = ([string]$shaResponse.Content).Trim() }

			$zipUrl = "https://codeload.github.com/$Repo/zip/refs/heads/$Branch"
			Write-Host "Téléchargement: $zipUrl"
			Invoke-WebRequest -UseBasicParsing -Headers @{ "User-Agent" = "OpenRA-mod-updater" } $zipUrl -OutFile "$tmp\mod.zip"
			Expand-Archive -LiteralPath "$tmp\mod.zip" -DestinationPath $tmp

			$src = Get-ChildItem $tmp -Directory | Where-Object { Test-Path "$($_.FullName)\mods\fictifs\mod.yaml" } | Select-Object -First 1
			if (-not $src) { throw "Archive GitHub invalide : mods/fictifs/mod.yaml introuvable." }

			# Remplace entièrement le contenu du mod.
			foreach ($d in @("mods\fictifs", "OpenRA.Mods.Fictifs"))
			{
				if (Test-Path $d) { Remove-Item -Recurse -Force $d }
			}

			# Ne jamais écraser le moteur ni les outils de build/launch Windows.
			# update.ps1/update.sh sont volontairement mis à jour aussi (ce script tourne depuis %TEMP%).
			$excluded = @(
				"engine", "engine_temp", "bin", "obj", ".git",
				"update.log", "update-result.txt", "user.config", ".version-commit",
				"make.ps1", "make.cmd", "INSTALL.bat",
				"JOUER.bat", "jouer.sh", "launch-game.cmd", "launch-game.sh",
				"launch-dedicated.cmd", "launch-dedicated.sh", "utility.cmd", "utility.sh",
				"WINDOWS.md", "mod.config"
			)
			foreach ($item in (Get-ChildItem -LiteralPath $src.FullName -Force))
			{
				if ($excluded -contains $item.Name) { continue }
				Copy-Item -LiteralPath $item.FullName -Destination . -Recurse -Force
			}

			if ($sha) { Set-Content ".version-commit" $sha -Encoding ASCII }
		}
		catch
		{
			Write-Host $_
			$result = "Échec du téléchargement, voir update.log"
		}
		finally
		{
			Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
		}
	}
	elseif ($result -eq $ok)
	{
		$result = "Dépôt GitHub inconnu, mise à jour impossible"
	}

	if ($result -eq $ok)
	{
		Write-Host "Compilation..."
		& .\make.cmd all
		if ($LASTEXITCODE -ne 0) { $result = "Échec de la compilation, voir update.log" }
	}
}
catch
{
	Write-Host $_
	Write-Host ($_ | Format-List * -Force | Out-String)
	$result = "Échec de la mise à jour : $($_.Exception.Message)"
}
finally
{
	Write-Host $result
	Set-Content "update-result.txt" $result -Encoding UTF8
	Stop-Transcript | Out-Null
}

# Ne relancer le jeu que si la mise à jour et la compilation ont réussi.
if ($result -eq $ok -and $GamePid) { Start-Process ".\launch-game.cmd" }
