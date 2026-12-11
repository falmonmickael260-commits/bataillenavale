# Bataille navale · Godot 4

## Jouer à plusieurs sur téléphone

1. Chaque joueur ouvre le même lien dans son navigateur.
2. L’hôte choisit **1 contre 1** ou **2 contre 2**, saisit son pseudo et crée un salon.
3. Les autres rejoignent avec le **code à quatre caractères** et sélectionnent leur équipe.
4. Chaque équipe place ses éléments sur sa grille **A1 à O20**. Le bouton **Remplir le reste** complète les cases manquantes. Chaque joueur clique ensuite sur **Prêt**.
5. Le joueur actif touche une case sur la carte adverse puis valide avec **Tirer**. En 2 contre 2, les coéquipiers jouent à tour de rôle.

Par camp, la flotte compte huit bateaux de 2, 2, 3, 4, 4, 7, 7 et 8 cases. Les six bonus comprennent le bonus surprise, et les cinq malus sont présents. Les cartes adverses sont privées et les indices ne sont visibles que par l’équipe concernée. Le journal et les règles se trouvent dans **Infos**.

Une partie en cours se met en pause si un joueur est déconnecté. Rouvre le jeu dans le même onglet pour retrouver sa place. Les salons sont en mémoire et expirent après une heure d’inactivité ou un redémarrage du serveur.

## Ouvrir et héberger le projet

- Importe `project.godot` dans **Godot 4.5 ou plus récent** et appuie sur **F5**. Le mode arbitre reste accessible depuis le menu.
- Pour jouer en réseau depuis l’éditeur, démarre `godot --headless --path . --script res://room_server.gd`. Les clients locaux se connectent à `ws://127.0.0.1:8081`.
- Pour le navigateur, exporte le jeu avec le préréglage **Web** dans `build/index.html`, puis démarre `node scripts/serve.mjs` (Node 22 et Godot dans le PATH). Le Dockerfile construit et lance ces deux composants sur le même service. Le contrôle de santé répond sur `/healthz`.
- Les tests réseau se lancent avec `python3 tests/test_rooms.py` après installation de `websockets>=14,<17`.
