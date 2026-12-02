# Changelog — iCrashDiag

Généré par `git-cliff` depuis les messages de commit (trailer `Changelog-FR:`), à chaque
livraison par `scripts/livrer.sh`. Ne pas éditer à la main : la prochaine livraison l'écrase.
Les versions jusqu'à 1.3.1 sont **générées depuis les sujets de commit** (aucun trailer
n'existait) — elles disent CE QUI a changé, pas POUR QUI.

## [1.5.0] — 2026-12-02

### Nouveautés
- Un écran qui se lit — Les redémarrages sont comptés à part des erreurs, la barre de gauche liste les téléphones, le verdict tient en une phrase et plus aucun pourcentage inventé ne s'affiche. `analyse` (9609f37)
- Les journaux regroupés par cause — Les journaux identiques tiennent en une ligne (« 250 × même code, du 29 nov. au 1er déc. »), chacun reste visible en la dépliant ou dans la liste par date. `journaux` (bbc3a83)
- Les causes possibles d'un code — Un code décodé liste ce qui peut le provoquer, de la nappe débranchée à la pièce elle-même, et chaque source s'ouvre d'un clic. `diagnostic` (b89459d)
- Cas réels — Sous chaque code décodé, l'app montre ce que d'autres réparateurs ont fait sur le même modèle et si ça a réglé le téléphone, avec la source ; un bouton note ce qui a réglé le vôtre. `cas` (003ab7e)


### Correctifs
- Réparation sans note interne — Les étapes de réparation n'affichent plus la note de mise au point de la table des pièces. `diagnostic` (50a1bf8)


### Base de connaissance
- Pièces compatibles — Les causes possibles ne disent plus qu'une pièce compatible échoue par principe : certaines fonctionnent, l'app propose d'en essayer une autre avant de conclure. `pieces` (ddf7efa)

## [1.4.0] — 2026-12-01

### Nouveautés
- Une seule synthèse — La fenêtre répond d'abord à « qu'est-ce qui est cassé ? » : un verdict, la cause, ses preuves et sa chronologie ; un clic sur le verdict ouvre ses journaux. `analyse` (e1d2ffe)
- Nouvelle fenêtre — Menu de gauche plus léger, iPhone en premier, et un dossier de journaux se dépose sur l'icône ou s'ouvre depuis le Finder. `fenetre` (1e986ee)
- La page de l'iPhone branché — Ses journaux sont lus dès qu'il est branché et leur verdict s'affiche sur sa page, à côté de son écran en direct, de sa batterie, de son stockage et de son identité ; rien n'est enregistré. `usb` (4b1e691)
- La pièce lue dans le code — Le verdict nomme la pièce d'après le code SMC ou le capteur manquant et le modèle exact, à partir d'une table sourcée ; un code inconnu pour ce modèle est dit tel quel. `diagnostic` (7719271)
- Le verdict montre sa preuve — La ligne du journal, la certitude et la source du verdict s'affichent ; une lecture par mots-clés est signalée comme approximative. `analyse` (4a9410b)


### Correctifs
- Lecture USB sans rien installer — Les outils qui lisent l'iPhone sont inclus dans l'app : plus de faux message « outil introuvable », et l'app livrée est correctement signée. `usb` (5b54180)
- Dates et capteurs justes — Un journal sans heure prend la date de son nom de fichier au lieu de « maintenant », et la liste des capteurs manquants ne contient plus de texte parasite. `analyse` (1a4a382)
- Historique plus sûr — Rouvrir un dossier ne le liste plus plusieurs fois, et supprimer une ligne de l'historique n'efface jamais vos propres fichiers. `historique` (1cbae2e)
- Achat Pro toujours visible — Le bouton d'achat ne glisse plus sous le bas de la fenêtre, et l'on peut fermer l'offre à tout moment. `licence` (b24766b)
- Les journaux restent sur l'iPhone — Importer les journaux d'un iPhone ne les efface plus de son téléphone : l'extraction les copie, elle ne les déplace plus. `usb` (1081cae)
- Verdict fondé sur les vraies pannes — Les fichiers de statistiques d'Apple ne noient plus un défaut matériel, et la cause est trouvée plus juste et bien plus vite. `diagnostic` (4f3a73b)
- Une analyse à la fois — Ouvrir un dossier pendant la lecture d'un iPhone ne mélange plus leurs journaux, et un dossier surveillé n'ajoute plus ses nouveaux fichiers à l'analyse d'un autre. `analyse` (360e18d)
- Lecture USB qui ne reste plus bloquée — Si l'iPhone ou son service USB cesse de répondre pendant la copie des journaux, l'app s'arrête d'attendre au lieu de rester sur « lecture » indéfiniment. `usb` (a808537)
- Analyses qui ne se mélangent plus — Ouvrir un dossier, relire l'iPhone ou rouvrir une session pendant qu'une autre analyse tourne n'écrit plus jamais ses journaux dans celle qui est à l'écran. `analyse` (0669593)
- Lecture d'un iPhone lent menée au bout — Une copie de journaux qui avance lentement n'est plus interrompue au bout de trois minutes de silence de l'outil. `usb` (d9caa1c)
- Historique qui relit tout l'iPhone — Une analyse rouverte reprend tous les journaux de l'extraction, y compris ceux que l'iPhone a rangés dans « Retired » : le verdict ne change plus d'une ouverture à l'autre. `historique` (84dc0e1)
- Montre appairée mise à part — Les journaux de l'Apple Watch rangés dans l'extraction d'un iPhone restent listés mais ne comptent plus dans le verdict de l'iPhone. `analyse` (a7d81c8)
- Gravité et origine séparées — Une panne « critique » d'origine logicielle ou indéterminée (mémoire saturée, blocage du processeur…) ne désigne plus une pièce à changer ; seule une origine matérielle le fait. `analyse` (0344c71)
- Fin du faux « capteur de proximité » — Un iPhone qui plante n'est plus annoncé « capteur de proximité » parce que le nom d'un pilote système contient « prox ». `kb` (9f2d07d)


### Documentation
- add improvements design spec 2026-04-13 (généré depuis le sujet) (6ac571a)


### Base de connaissance
- Base de connaissances 2026.11.23 — 272 motifs de panne connus : cinq nouveaux (batterie, port de charge, mise à jour sans code documenté), quatre affinés, et un blocage de l'écran d'accueil n'est plus pris pour une panne matérielle. Les anciennes versions de l'app la reçoivent aussi. (9c3d9d0)

## [1.3.1] — 2026-04-13

### Nouveautés
- dynamic changelog — WhatsNew + About both driven by Changelog.swift (généré depuis le sujet) (7f1698f)
- License tab — Free vs Pro comparison table (généré depuis le sujet) (f57f46f)


### Correctifs
- license bypass on session restore + permission manager (généré depuis le sujet) (08c5720)
- full license audit — 4 bypass vectors closed (généré depuis le sujet) `security` (afd08da)
- v1.3.1 — verdict from all logs, permission onboarding UX (généré depuis le sujet) (c1434de)


### Documentation
- add CLAUDE.md — strict agent guide with release process (généré depuis le sujet) (4aaf2fd)
- update CLAUDE.md — tags and releases now on GitHub (généré depuis le sujet) (2b800c7)


### Entretien
- bump version to 1.3.1, add changelog entry (généré depuis le sujet) (82eb303)

## [1.3.0] — 2026-04-13

### Nouveautés
- v1.3.0 — audit fixes, live KB reload, settings button, language auto-detect (généré depuis le sujet) (25855da)

## [1.2.0] — 2026-04-12

### Nouveautés
- freemium teaser — show all logs, blur+lock beyond 50 files (généré depuis le sujet) (6cbe997)
- 150-pattern knowledge base + connected device dashboard (généré depuis le sujet) (4ab6a20)
- expand knowledge base to 168 patterns (+18 from research agent) (généré depuis le sujet) (57754b2)
- +20 patterns from live XNU source (apple-oss-distributions/xnu) (généré depuis le sujet) (949e8d3)
- KB reaches 286 patterns — agent batch merge (généré depuis le sujet) (9ef6fda)
- OG tags, updated pricing, Gumroad URL, Gatekeeper FAQ (généré depuis le sujet) `website` (ab338c6)


### Correctifs
- remove 19 duplicate patterns — 286 → 267 unique patterns (généré depuis le sujet) (8bef369)
- remove AppViewModel.current static ref, use NotificationCenter for license unlock (généré depuis le sujet) `security` (d5d95cd)
- store observer token, fix MainActor isolation, make unlockAllCrashes private, re-lock on deactivate (généré depuis le sujet) `security` (5620203)
- move grace period timestamp from UserDefaults to Keychain (généré depuis le sujet) `security` (85cd902)
- use kSecAttrAccessibleWhenUnlocked, check SecItemAdd status (généré depuis le sujet) `security` (ca939af)
- replace force-unwrap URL! with safe optional binding (E1) (généré depuis le sujet) `crash` (b7488de)

## [1.1.0] — 2026-04-10

### Nouveautés
- expand knowledge base — 28 patterns, 21 components (généré depuis le sujet) (6e5eb6d)
- package as proper .app bundle with icon (généré depuis le sujet) (8b2a9c1)
- UI polish, stethoscope icon, device info (généré depuis le sujet) (2771c9c)
- progressive loading + polished animations (généré depuis le sujet) (f3a2cb9)
- license backend, Swift freemium gate, and landing page (généré depuis le sujet) (7eee0ad)
- quick filters, confidence %, drag-drop, hardware gauge, site redesign (généré depuis le sujet) (8205b8e)


### Correctifs
- critical bundle loading, pattern detection, icon color (généré depuis le sujet) (d0bf46a)


### Entretien
- ignore license-worker node_modules (généré depuis le sujet) (c62a00d)
- untrack license-worker/node_modules from git (généré depuis le sujet) (9a16536)

## [1.0.0] — 2026-04-10

### Nouveautés
- complete iCrashDiag v1.0 — native macOS crash log analyzer (généré depuis le sujet) (7360e62)


### Documentation
- add iCrashDiag design specification (généré depuis le sujet) (69f1427)
- implementation plan — 17 tasks for full iCrashDiag build (généré depuis le sujet) (f40ab03)


