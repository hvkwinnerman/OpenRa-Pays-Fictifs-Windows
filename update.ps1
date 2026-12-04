# Mise à jour du mod depuis GitHub (Windows), lancée par le bouton
# « Mettre à jour » du menu principal (ou à la main).
#   update.ps1 [pid du jeu à attendre] [dépôt owner/nom] [branche]
# Attend la fermeture du jeu, récupère la dernière version (git pull, ou
# le ZIP de GitHub pour une installation sans git), recompile, relance.
param([string]$GamePid, [string]$Repo, [string]$Branch = "main")

Set-Location $PSScriptRoot
Start-Transcript -Path "update.log" | Out-Null

$ok = "Mise à jour installée"
$result = $ok

try
{
	if (-not $Repo)
	{
		$url = git config --get remote.origin.url 2>$null
		if ($url) { $Repo = ($url -replace '.*github.com[:/]', '') -replace '\.git$', '' }
	}

	Write-Host "== Mise à jour de $Repo ($Branch)"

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

	if ($result -eq $ok -and (Test-Path ".git") -and (Get-Command git -ErrorAction SilentlyContinue))
	{
		git pull --ff-only --autostash origin $Branch
		if ($LASTEXITCODE -ne 0) { $result = "Échec de la mise à jour (git pull), voir update.log" }
	}
	elseif ($result -eq $ok -and $Repo)
	{
		$tmp = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid())
		New-Item -ItemType Directory $tmp | Out-Null
		try
		{
			$headers = @{ "Accept" = "application/vnd.github.sha"; "User-Agent" = "OpenRA-mod-updater" }

			# PowerShell 5.1 renvoie un tableau d'octets pour ce type de réponse :
			# il faut le décoder avant d'appeler Trim(), sinon toute la mise à jour échoue.
			$shaResponse = Invoke-WebRequest -UseBasicParsing -Headers $headers "https://api.github.com/repos/$Repo/commits/$Branch"
			if ($shaResponse.Content -is [byte[]])
				{ $sha = [Text.Encoding]::UTF8.GetString($shaResponse.Content).Trim() }
			else
				{ $sha = ([string]$shaResponse.Content).Trim() }

			Invoke-WebRequest -UseBasicParsing "https://github.com/$Repo/archive/refs/heads/$Branch.zip" -OutFile "$tmp\mod.zip"
			Expand-Archive "$tmp\mod.zip" -DestinationPath $tmp

			$src = Get-ChildItem $tmp -Directory | Where-Object { Test-Path "$($_.FullName)\mods\fictifs\mod.yaml" } | Select-Object -First 1
			if (-not $src) { throw "Archive GitHub invalide : mods/fictifs/mod.yaml introuvable." }

			# Remplace entièrement le contenu du mod : un fichier supprimé sur GitHub ne doit
			# pas rester ici, sinon l'empreinte de version diffère des autres joueurs.
			foreach ($d in @("mods\fictifs", "OpenRA.Mods.Fictifs"))
			{
				if (Test-Path $d) { Remove-Item -Recurse -Force $d }
			}

			# Le moteur est une dépendance gérée par make.ps1 : ne jamais l'écraser avec
			# l'archive GitHub (cela écraserait les correctifs locaux et les binaires).
			# Les scripts racine corrigés localement sont aussi protégés : ils ne font pas
			# partie de l'empreinte du mod et ne doivent pas être remplacés par l'archive.
			$excluded = @(
				"engine", "engine_temp", "bin", "obj", ".git",
				"update.log", "update-result.txt", "user.config", ".version-commit",
				"update.ps1", "update.sh", "make.ps1", "make.cmd", "INSTALL.bat",
				"JOUER.bat", "jouer.sh", "launch-game.cmd", "launch-game.sh",
				"launch-dedicated.cmd", "launch-dedicated.sh", "utility.cmd", "utility.sh",
				"WINDOWS.md"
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
	$result = "Échec de la mise à jour, voir update.log"
}
finally
{
	Write-Host $result
	Set-Content "update-result.txt" $result -Encoding UTF8
	Stop-Transcript | Out-Null
}

# Ne relancer le jeu que si la mise à jour et la compilation ont réussi :
# sinon on relançait l'ancienne DLL avec les nouveaux fichiers (plantage au démarrage).
if ($result -eq $ok -and $GamePid) { Start-Process ".\launch-game.cmd" }
