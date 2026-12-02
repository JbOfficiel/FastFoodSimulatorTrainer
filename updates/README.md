# Canal de mise à jour automatique

Le client Windows x64 2.0.0 contient le module 1.8 et consulte automatiquement updates/latest.json au démarrage. Il est réservé aux parties solo. Une installation est reportée si le jeu est ouvert. Aucun fichier du jeu ou de sauvegarde n'est hébergé ici.

## Publication
- Module : publier updates/module-X.Y.Z.lua (ou X.Y.lua), première ligne : -- FFTLIVE-MODULE protocol=1 version=X.Y.Z. Puis renseigner module.version et module.sha256 (SHA-256 du fichier exact) dans le manifeste.
- Application Windows x64 : publier updates/app-X.Y.Z.exe puis renseigner app.version et app.sha256. Le client contrôle le format PE64 et le SHA-256 avant remplacement.
- Publier les fichiers avant le manifeste. Ne pas modifier les anciennes versions. Pour la version initiale 1.8 / 2.0.0, les fichiers de base sont incorporés au client ; il n'y a pas de nouvelle version distante à télécharger.
- Le dépôt est public en lecture. Restreindre les droits d'écriture. Les sommes de contrôle ne constituent pas une signature de code indépendante.

Le canal initial est configuré. Une mise à jour ne devient disponible qu'après publication réelle du fichier et de son manifeste.
