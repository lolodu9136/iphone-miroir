# Écran par code

Affiche l'écran d'un iPhone (iOS 27) dans un navigateur, même sur un autre réseau.
Le navigateur affiche un code à 6 chiffres, tu le tapes sur l'iPhone, et la vidéo démarre.

- `server/` : le site et le serveur de codes (Node.js)
- `ios/` : l'app iPhone (Swift)
- `.github/workflows/ipa.yml` : compile l'app sans Mac

## 1. Mettre le projet sur GitHub

Crée un dépôt **public** (les compilations sur Mac y sont gratuites) et envoie tout le contenu
de ce dossier. Vérifie que le dossier `.github` est bien présent : il est caché sur Mac et Linux.

## 2. Mettre le site en ligne

Sur render.com : New > Blueprint, puis choisis ton dépôt. `render.yaml` règle tout le reste.
Tu obtiens une adresse du type `https://ecran-code-xxxx.onrender.com`.
Avec l'offre gratuite, le site s'endort sans visite : la première ouverture peut être lente.

Sur ton propre serveur : `cd server && npm install && npm start` (port 3000), derrière un proxy HTTPS.
Mets `TRUST_PROXY=1` seulement s'il y a un proxy devant.

## 3. Installer l'app sur l'iPhone

**Sans Mac**
1. Sur GitHub : onglet Actions > « Construire l'app iPhone » > Run workflow.
2. Télécharge `EcranCode-ipa` et décompresse-le pour avoir `EcranCode.ipa`.
3. Installe-le avec Sideloadly ou AltStore et ton identifiant Apple.

**Avec un Mac et Xcode 27**
1. `brew install xcodegen && cd ios && xcodegen generate && open EcranCode.xcodeproj`
2. Dans Signing & Capabilities, choisis ton équipe et change l'identifiant de l'app, puis Run.

Avec un compte Apple gratuit, l'app est à réinstaller tous les 7 jours.
L'iPhone peut demander d'activer le mode développeur (Réglages > Confidentialité et sécurité).

## 4. Utiliser

1. Ouvre le site sur l'ordinateur : un code s'affiche.
2. Dans l'app, mets l'adresse du site (une seule fois), tape le code, puis « Partager mon écran ».
3. Choisis tout l'écran dans la fenêtre d'Apple.

## Si la connexion échoue entre deux réseaux

Certains réseaux (4G/5G, entreprise) bloquent la connexion directe. Il faut alors un relais TURN :
coturn sur un petit serveur, ou un service hébergé. Ajoute ces variables au serveur :

| Variable | Valeur |
| --- | --- |
| `TURN_URLS` | `turn:exemple.fr:3478,turns:exemple.fr:5349` |
| `TURN_SECRET` | le secret coturn (`use-auth-secret`) |
| `TURN_USERNAME` et `TURN_CREDENTIAL` | à la place de `TURN_SECRET`, si le service donne des identifiants fixes |

## Limites

- Image seulement, pas le son.
- Pas de contrôle de l'iPhone à distance.
- Les vidéos protégées (Netflix, etc.) donnent en général un écran noir.
