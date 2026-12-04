#!/bin/bash
# Mise à jour du mod depuis GitHub, lancée par le bouton « Mettre à jour »
# du menu principal (ou à la main : ./update.sh).
#   ./update.sh [pid du jeu à attendre] [dépôt owner/nom] [branche]
# Attend la fermeture du jeu, récupère la dernière version (git pull, ou
# le ZIP de GitHub pour une installation sans git), recompile, relance.

cd "$(dirname "$0")" || exit 1
PID="$1"
REPO="$2"
BRANCH="${3:-main}"

if [ -z "$REPO" ]; then
	REPO=$(git config --get remote.origin.url 2>/dev/null | sed -E 's#.*github.com[:/]##; s#\.git$##')
fi

echo "== Mise à jour de $REPO ($BRANCH) — $(date)"

if [ -n "$PID" ]; then
	echo "Attente de la fermeture du jeu…"
	for i in $(seq 1 120); do
		kill -0 "$PID" 2>/dev/null || break
		sleep 1
	done
	if kill -0 "$PID" 2>/dev/null; then
		RESULT="Échec de la mise à jour : le jeu ne s'est pas fermé"
	fi
fi

# Moteur .NET 6 : autorise un .NET plus récent s'il est le seul installé.
export DOTNET_ROLL_FORWARD="${DOTNET_ROLL_FORWARD:-LatestMajor}"

RESULT="${RESULT:-Mise à jour installée}"

if [ "$RESULT" = "Mise à jour installée" ] && [ -d .git ] && command -v git >/dev/null 2>&1; then
	if ! git pull --ff-only --autostash origin "$BRANCH"; then
		RESULT="Échec de la mise à jour (git pull), voir update.log"
	fi
elif [ "$RESULT" = "Mise à jour installée" ] && [ -n "$REPO" ]; then
	TMP=$(mktemp -d)
	SHA=$(curl -fsSL -H "Accept: application/vnd.github.sha" "https://api.github.com/repos/$REPO/commits/$BRANCH" || true)
	if curl -fL -o "$TMP/mod.zip" "https://github.com/$REPO/archive/refs/heads/$BRANCH.zip" \
		&& unzip -q "$TMP/mod.zip" -d "$TMP"; then
		SRC=$(find "$TMP" -mindepth 1 -maxdepth 1 -type d -exec test -f '{}/mods/fictifs/mod.yaml' ';' -print | head -n 1)
		if [ -z "$SRC" ]; then
			RESULT="Archive GitHub invalide, voir update.log"
		else
			# Remplace entièrement le contenu du mod : un fichier supprimé sur GitHub ne doit
			# pas rester ici, sinon l'empreinte de version diffère des autres joueurs.
			rm -rf mods/fictifs OpenRA.Mods.Fictifs

			# Ne jamais écraser le moteur : c'est une dépendance gérée par make.
			for item in "$SRC"/* "$SRC"/.[!.]*; do
				[ -e "$item" ] || continue
				name=$(basename "$item")
				# Le moteur et les scripts racine corrigés localement ne font pas partie
				# du contenu du mod : ne jamais les remplacer par l'archive GitHub.
				case "$name" in
					engine|engine_temp|bin|obj|.git|update.log|update-result.txt|user.config|.version-commit) continue ;;
					update.ps1|update.sh|make.ps1|make.cmd|INSTALL.bat|JOUER.bat|jouer.sh) continue ;;
					launch-game.cmd|launch-game.sh|launch-dedicated.cmd|launch-dedicated.sh) continue ;;
					utility.cmd|utility.sh|WINDOWS.md) continue ;;
				esac
				cp -R "$item" .
			done
			if [ -n "$SHA" ]; then printf '%s' "$SHA" > .version-commit; fi
		fi
	else
		RESULT="Échec du téléchargement, voir update.log"
	fi
	rm -rf "$TMP"
elif [ "$RESULT" = "Mise à jour installée" ]; then
	RESULT="Dépôt GitHub inconnu, mise à jour impossible"
fi

if [ "$RESULT" = "Mise à jour installée" ]; then
	echo "Compilation…"
	if ! make; then
		RESULT="Échec de la compilation, voir update.log"
	fi
fi

echo "$RESULT"
echo "$RESULT" > update-result.txt

# Ne relancer le jeu que si tout a réussi : sinon on relançait l'ancienne DLL
# avec les nouveaux fichiers (plantage « Cannot locate type: FictifsLoadScreen »).
if [ "$RESULT" = "Mise à jour installée" ] && [ -n "$PID" ]; then exec ./launch-game.sh; fi
