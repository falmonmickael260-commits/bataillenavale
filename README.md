# Bataille navale · Table de navigation

1. Décompresse l’archive.
2. Dans Godot 4.5 ou version suivante, importe le fichier `project.godot`.
3. Appuie sur **F6** depuis la scène principale ou sur **F5** pour lancer le jeu.

Chaque équipe dispose de ses propres commandes. Choisis un bateau, un bonus ou un malus, puis clique sur la position dictée ou saisis ses coordonnées. Le bouton **Retirer** est disponible lorsque tu sélectionnes un élément déjà placé. Les placements et les tirs sont enregistrés sur l’appareil.

Pour produire une version navigateur, installe les modèles d’exportation de ta version de Godot. Dans **Projet → Exporter**, utilise le préréglage **Web** et choisis le dossier de destination. Sers le dossier exporté via HTTP.

## Salons privés : 1 contre 1 ou 2 contre 2

**Jouer en ligne** ouvre un mode séparé de la table d’arbitrage. Choisis le mode à la création du salon, puis partage son code à quatre caractères. Les autres sélectionnent une équipe et rejoignent le salon avec leur pseudo. La grille va de **A1 à M13**. Les deux coéquipiers voient et placent ensemble leur flotte de **sept bateaux** (2, 2, 3, 4, 4, 7 et 8 cases). L’écran permet de choisir le bateau, la position et l’orientation.

Les salons se jouent **sans bonus ni malus**. Une fois la flotte placée, chaque joueur clique sur **Prêt** ; la partie démarre automatiquement quand tout le monde est prêt et connecté. **Un seul tir par tour, même après un touché ou un coulé**, comme dans la [notice Hasbro](https://instructions.hasbro.com/api/download/A3264_fr-fr_battleship-classic-board-game-strategy-game.pdf). En 2 contre 2, les coéquipiers alternent à chaque prise de main. Le serveur calcule les résultats et ne transmet pas les positions non révélées de la flotte adverse. Tous les joueurs voient le projectile et son impact. Les salons sont en mémoire : un redémarrage du serveur les ferme, comme une heure sans activité. En cas de coupure, rouvrir le même salon dans le même onglet permet de reprendre.

### Tester et héberger le mode en ligne

- **Dans Godot** : démarre le serveur avec `godot --headless --path . --script res://room_server.gd`, puis ouvre plusieurs instances du jeu. Renseigne `ws://127.0.0.1:8081` dans le salon pour une partie sur le même ordinateur. Pour des joueurs sur le même réseau, remplace l’adresse par celle de l’ordinateur qui héberge le serveur.
- **Dans un navigateur** : exporte le jeu avec le préréglage **Web** dans `build/index.html`, puis lance `node scripts/serve.mjs` (Node 22 et Godot dans le PATH). Ouvre `http://localhost:8080`. La passerelle sert le jeu et fait passer les connexions WebSocket à Godot sur `/rooms`. En production, partage l’URL **HTTPS** de ce service, pas celle du port Godot. Le Dockerfile permet de construire et lancer le tout comme un seul service, notamment sur Railway. La vérification de santé est `/healthz`.
- **Tests du multijoueur** : `python3 -m pip install 'websockets>=14,<17'` puis `python3 tests/test_rooms.py`. Le test ouvre de vraies connexions au serveur Godot, en duel et en 2 contre 2, et vérifie notamment les placements, les tours, les résultats et la reconnexion.
