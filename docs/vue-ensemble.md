# Comprendre le homelab en 5 minutes

Après cette page, vous saurez comment votre code arrive en production, ce qui relève de vous, et quelle est votre
prochaine action. Les détails viennent ensuite : le [tutoriel](https://github.com/aslon/homelab-tenant-template) pour
votre première app, l'[usage courant](usage.md) au quotidien, la [référence](reference.md) pour les règles exactes.

## 1. Ce que vous pouvez héberger

Des **applications web conteneurisées**, avec ou sans base de données. Vous livrez **par git** : vous décrivez dans un
dépôt ce qui doit tourner, la plateforme l'applique. Vous n'avez accès à aucun serveur, et vous n'en avez pas besoin.

Deux limites à accepter avant de commencer :

- **Disponibilité** : un seul serveur sur une fibre domestique, sans engagement de service. Des coupures sont
  possibles.
- **Données** : rien n'est sauvegardé par la plateforme. Une base de données tourne dans votre espace, et vous la
  sauvegardez vous-même.

## 2. Comment fonctionne un déploiement

<p align="center"><img src="images/deploiement.svg" alt="Votre dépôt de code (la CI construit une image), puis votre dépôt de déploiement (des pull requests choisissent l'image : dev automatique, prod validée par vous), puis Argo CD (applique les changements), vers dev et prod ; la même image passe de dev à prod par une pull request que vous fusionnez" width="760"></p>

**Fusionner sur `main`, c'est déployer** : il n'y a pas d'autre geste. La plateforme n'a pas accès à votre dépôt de
code ; elle récupère uniquement les images publiées sur votre registre et les fichiers de votre dépôt de déploiement.

Pour démarrer, le modèle range le code et le déploiement dans **un seul dépôt** : c'est plus simple, et vous les
séparerez plus tard si besoin.

Vos applications sont accessibles en HTTPS par Cloudflare. Aucun port du serveur n'est exposé directement à Internet,
et les accès privés sont protégés par une authentification.

## 3. Dev et production

| | Dev | Prod |
|---|---|---|
| Rôle | Essayer, valider une version | Servir vos utilisateurs |
| Adresse | `https://<app>.alson-dev.fr` | `https://<app>.alson-lab.fr` |
| Qui voit l'app | Vos membres seulement | Tout Internet (ou vos membres, sur demande) |

Les deux environnements sont identiques et appliquent les mêmes règles. Une version passe de dev à prod **par une
pull request qui recopie la même image** : on met en production ce qui a été testé, sans reconstruire. Les données
et les secrets, eux, restent propres à chaque environnement.

**Dev et prod sont deux dossiers, pas deux branches.** Tout vit sur la branche `main` de votre dépôt de déploiement ;
chaque cluster n'en lit que son dossier :

```text
deploy/<app>/
├── base/    lu par dev et par prod (ce qui est commun)
├── dev/     lu par le cluster dev seulement    → https://<app>.alson-dev.fr
└── prod/    lu par le cluster prod seulement   → https://<app>.alson-lab.fr
```

Une nouvelle version suit donc trois étapes :

1. votre CI construit l'image et la publie ;
2. une PR change l'image dans `dev/`, et sa fusion la met en dev ;
3. une fois la version validée, une PR recopie **la même** image dans `prod/`, et sa fusion la met en prod.

Avec le modèle de dépôt, les étapes 1 et 2 sont automatiques (workflow **livrer**). Pour l'étape 3, vous publiez une
version (onglet Releases, numéro proposé) ; la PR prod vous est alors proposée, et vous validez la prod en la
fusionnant.

Une branche sert seulement à préparer un changement relu par PR : elle n'est jamais déployée. Il n'y a ni branche
`dev` ni branche `prod`.

## 4. Qui fait quoi, et ce qui est garanti

Votre code arrive en production sans relecture de l'admin. Ce sont les règles de la plateforme qui le permettent :

- **Chaque application est isolée** des autres et soumise à des restrictions de réseau, de permissions et de
  ressources, afin de limiter les risques pour les autres projets.
- **Seuls les membres déclarés de votre projet** accèdent à vos outils et à votre app de dev, avec leur compte GitHub
  et une double authentification.
- **Ce qui sort des règles est refusé** à l'entrée, et une vérification automatique vous le signale dès la pull
  request, avant la fusion.
- **Les secrets ne sont jamais en clair** dans git : ils sont chiffrés pour un seul environnement.

| La plateforme garantit | Vous êtes responsable de |
|---|---|
| L'isolation entre projets | La relecture de ce que vous fusionnez : une fusion part en production |
| Le refus de ce qui sort des règles | La protection de votre branche `main` (PR et check obligatoires) |
| L'accès réservé aux personnes admises | L'authentification de votre app en prod, ouverte à Internet |
| Le chiffrement des secrets | **La sauvegarde de vos données** |

Sur cette plateforme, un volume retiré de votre dépôt est supprimé avec ses données (c'est le comportement
configuré) : l'[usage courant](usage.md#vos-données) explique comment le protéger et comment sauvegarder.

## 5. Comment commencer

**Pour commencer**, il vous faut seulement : savoir utiliser git et GitHub (branches, pull requests), savoir
construire une image Docker, et un compte GitHub par membre. Conseillé : [`gh`](https://cli.github.com) (GitHub CLI),
qui crée et règle votre dépôt en une ligne. Le modèle fournit une app d'exemple prête à déployer : vous n'écrivez
aucun fichier Kubernetes pour votre premier déploiement.

**Selon vos besoins, plus tard** : les bases de Kubernetes pour adapter l'exemple à votre app, `kubeseal` pour une
image privée et pour les secrets, `kubectl` pour lire l'état de vos apps en dev. Chaque outil est présenté au moment
où il sert.

<p align="center"><img src="images/parcours.svg" alt="1. Vous : donnez votre compte GitHub à l'admin, une fois. 2. L'admin : vous admet sur le homelab. 3. Vous : une ligne crée votre dépôt et dépose votre demande de projet. 4. L'admin : valide votre demande ; vous fusionnez la première pull request, votre app est en ligne en dev. 5. Vous : la prod, quand vous êtes prêts." width="760"></p>

Envoyez d'abord votre compte GitHub à l'admin, une fois : il vous admet sur le homelab. Ensuite, une ligne crée votre
dépôt à partir du [modèle](https://github.com/aslon/homelab-tenant-template) et dépose votre demande de projet au guichet, que l'admin valide ; le premier
projet et les suivants s'ouvrent de la même façon. Il vous faut d'autres membres, une prod réservée ou plus de
ressources ? La même commande écrit votre demande dans un fichier, à envoyer à l'admin.

**Prochaine action** : le [tutoriel du modèle](https://github.com/aslon/homelab-tenant-template#readme), qui suit cet
ordre.

## Glossaire

Les mots du guide, en une phrase chacun.

| Mot | Ce qu'il veut dire ici |
|---|---|
| Dépôt de déploiement | Le dépôt git qui décrit ce qui doit tourner (dossier `deploy/`). C'est lui que la plateforme lit. |
| Cluster | Un environnement d'exécution complet. Le homelab en a deux, séparés : dev et prod. |
| Argo CD | L'outil qui lit votre dépôt de déploiement et applique ce qu'il décrit, dans chaque cluster. Son écran montre l'état de vos apps. |
| Synced, Healthy | Dans Argo CD : « à jour avec `main` », et « l'app tourne ». |
| Namespace | L'espace réservé à une app dans un cluster, nommé `<projet>-<app>`. |
| Image | Votre application empaquetée (Docker), prête à tourner. |
| Registre | Le service qui stocke vos images : `ghcr.io` pour GitHub. |
| Tag | Une étiquette lisible posée sur une image (`sha-1a2b3c4d5e6f`, `v1.4.1`). Elle peut être déplacée. |
| Digest | L'empreinte `sha256:…` d'une image. Elle désigne un contenu précis, à l'octet près. |
| Rendu | Le YAML final, produit à partir de `base/` et de `dev/` ou `prod/`. C'est lui qui est déployé. |
| Check | Une vérification automatique affichée sous une PR, verte ou rouge. `homelab / verifier` rejoue les règles du homelab. |
| Workflow, run | Un automatisme GitHub Actions (un fichier de `.github/workflows/`) ; un run est une de ses exécutions, visible dans l'onglet Actions. |
| Fumée | La vérification faite après un déploiement : l'adresse `/health` de l'app doit répondre avec la version attendue. |
| Version (release) | Un numéro (`v1.4.1`) posé sur un état du code qui a tourné en dev. La publier propose la mise en prod. |
| PR « dev: », PR « prod: » | Les PR ouvertes par les workflows pour changer l'image d'un environnement. |
| GitHub App | Facultative. Une identité technique qui ouvre les PR de livraison à la place des workflows : en repli si un run **livrer** le demande, ou si votre code vit dans un autre dépôt. |
| Clé de déploiement | Le droit de lecture donné au homelab sur votre dépôt. |
| Access | Cloudflare Access, le portier devant chaque adresse privée : il vérifie qui vous êtes avant de laisser passer. |
| Authentik | Le service d'identité du homelab : il vous connecte par votre compte GitHub et demande un second facteur. |
| gVisor | Le bac à sable dans lequel tourne chaque app. Il isole les projets ; quelques images ne le supportent pas. |
| Secret scellé | Un secret chiffré pour un seul cluster (SealedSecret), qui peut être versé dans git. |
