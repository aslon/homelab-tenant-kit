# Consignes pour un assistant de code : dépôt de déploiement d'un projet du homelab

Ce dépôt décrit ce qui tourne pour le projet sur le homelab (Kubernetes, Argo CD). Il décrit le déploiement ; le
dossier `app/` (code et build) n'y est qu'une simplification pour la prise en main (voir Principe). Lis ces consignes avant de modifier quoi que ce soit.

Ce fichier vient du kit du homelab et se met à jour avec lui : ne le modifie pas. Les consignes propres au projet
vont dans un autre fichier (par exemple `CLAUDE.md`, après sa ligne `@AGENTS.md`).

## Contexte : la plateforme autour de ce dépôt

Un seul serveur, sur une fibre domestique, sans engagement de disponibilité. Deux clusters Kubernetes (k3s)
identiques : **dev** pour essayer, **prod** pour les utilisateurs. Les membres du projet n'ont accès à aucun serveur : ils livrent
uniquement par ce dépôt.

| Brique | Rôle pour le projet |
|---|---|
| **Argo CD** (un par cluster) | Lit `main` de ce dépôt et applique `deploy/<app>/dev/` ou `prod/`. Interface : `https://argocd-dev.alson-lab.fr` et `https://argocd.alson-lab.fr` ; les membres y voient les seules Applications du projet : état, journaux, relance ; « Sync » en dev seulement. C'est là qu'on voit pourquoi une livraison est refusée ou en échec (les runs de **livrer** et **fumee** le signalent dans Actions). |
| **Authentik** (un par cluster) | Identité : connexion par le compte GitHub déclaré à l'admin, plus une double authentification propre à Authentik. |
| **Cloudflare** | DNS et HTTPS, et un tunnel : aucun port du serveur n'est ouvert sur Internet. **Access** protège l'app de dev (ouverte à toute personne admise sur le homelab, pas aux seuls membres du projet : aucune donnée réelle en dev) et Argo CD (Applications du projet seulement) ; l'app de prod est publique, sauf demande. |
| **Traefik** | Routeur HTTP : l'Ingress de l'app relie son nom d'hôte au Service. Il est réglé par la plateforme, d'où l'interdiction des annotations Traefik. |
| **gVisor** | Bac à sable de chaque pod : certaines apps n'y fonctionnent pas, et les écritures disque sont plus lentes. |
| **Sealed Secrets** | Les secrets sont chiffrés avec `kubeseal`, une clé publique par cluster (`.github/homelab/sealing-dev.pem`, `sealing-prod.pem`) ; seul le cluster visé peut les déchiffrer. |
| **Stockage** | `tenant-local`, sur le disque du serveur. **Aucune sauvegarde par la plateforme** : le projet sauvegarde ses données lui-même. Un volume (PVC) retiré de `main` est **supprimé avec ses données** : chaque PVC qui porte des données doit avoir l'annotation `argocd.argoproj.io/sync-options: Prune=false,Delete=false`. |
| **kubectl** | En dev seulement : lecture et `exec` dans les namespaces du projet, par un tunnel et Authentik. Il ne modifie pas les ressources (le déploiement reste la fusion). Pas d'accès en prod. |

Ce que l'admin fixe, et que le projet ne change pas : son nom, son app (elle porte le nom du projet, sauf
exception), ses noms d'hôte et son namespace (`<projet>-<app>`), l'ouverture de la prod la première fois, les membres.

## Principe

- Dev et prod sont deux **dossiers** sur `main`, pas des branches : `deploy/<app>/dev/` (cluster dev),
  `deploy/<app>/prod/` (cluster prod), `deploy/<app>/base/` (les deux).
- Une fusion sur `main` déploie, en 3 minutes environ. Une branche ne sert qu'à préparer une PR.
- Livrer : PR qui change l'image (`newTag` et `digest`) dans `dev/kustomization.yaml`, puis, une fois validée, PR
  qui recopie **la même** image dans `prod/`. Jamais d'image reconstruite pour la prod.
- Livraison automatique (dossier `app/` du modèle) : **tests** joue les tests de l'app sur chaque PR qui touche
  `app/` ; après la fusion, **livrer** enchaîne tests, build, PR « dev: … » fusionnée dès que ses checks sont verts,
  fumée de dev, puis tient à jour le brouillon de release (numéro = dernière version + 1 sur la correction,
  modifiable), seulement si la fumée a vérifié dev (fumée sautée, aucune version : **promouvoir** après
  vérification). La prod part d'une **release publiée** par un membre : **publier** vérifie que son image est celle de
  dev, vérifiée (statut « dev » vert du commit, posé par **livrer**), puis ouvre la PR « prod: … (vX.Y.Z) » avec la même image. Les PR de livraison sont ouvertes par
  `GITHUB_TOKEN` ; le job **approuver**, seul à porter `actions: write`, approuve le run de CI de sa PR et d'aucune
  autre (`.github/scripts/approuver.sh`) ; repli : la GitHub App du projet (`HOMELAB_APP_CLIENT_ID`,
  `HOMELAB_APP_PRIVATE_KEY`) ; jamais de jeton personnel, jamais `actions: write` dans un autre job ;
  **valider la prod = relire et fusionner la PR « prod: »**, jamais fusionnée par un workflow ; ne publiez pas de
  release à la place d'un membre ; **promouvoir**, à la main, ouvre la PR « prod: » de dev ou d'une version publiée
  (retour arrière) ; une nouvelle PR ferme celles qu'elle remplace. À la fusion d'une PR « prod: » de **publier**,
  **fumee** relance le job « fumée prod » de ce run (un seul graphe, 30 jours au plus). Chaque fumée enregistre
  un déploiement des environnements GitHub `dev` et `prod` (Deployments), sans approbation obligatoire. **fumee**, après chaque fusion dans `deploy/<app>/dev`, `prod` ou `base` (sauf ce que le run **livrer** en cours ou le run **publier** de la version vérifie déjà), attend
  `ok <tag>` sur `/health` (6 min au plus) ; sauté en prod pour une app derrière Access ; non fait tant qu'un environnement sert la page d'exemple du modèle ; coupé par `HOMELAB_FUMEE=off`. Le code dans le dépôt de déploiement est une simplification pour la prise en main ; la cible est un dépôt de
  code séparé.

## Kustomize

- `kustomization.yaml` est une recette (`resources`, `namespace`, `labels`, `images`, `patches`), jamais une
  ressource : une ConfigMap, un Deployment, etc. vont dans leur propre fichier, déclaré dans `resources:` ou
  `patches:`.
- Une même ressource (kind et name) n'existe qu'une fois : dans `base/`, ou dans chaque environnement. Pour la
  changer dans un seul environnement, un patch dans `dev/` ou `prod/`.

## Règles du cluster (refus en CI ou dans Argo CD)

- Image : `nom:tag@sha256:…`, jamais `latest`, registres `rg.fr-par.scw.cloud`, `docker.io`, `ghcr.io`,
  `registry.k8s.io`, `quay.io`.
- Pod : `runtimeClassName: gvisor`, pas de root, `allowPrivilegeEscalation: false`, `drop: [ALL]`, seccomp
  `RuntimeDefault`, port supérieur à 1024, `terminationGracePeriodSeconds` au plus 30.
- Chaque conteneur : `limits` cpu, memory et ephemeral-storage ; chaque `emptyDir` : `sizeLimit`.
- Labels `app` et `team` (le nom du projet) sur Deployment, StatefulSet, CronJob et Job.
- Ingress : classe `traefik`, le nom d'hôte de l'app et lui seul, aucune annotation Traefik, pas de
  `defaultBackend`. Seule exception : une app protégée par Access (`access: true`, décidé par l'admin) porte sur
  chaque Ingress `traefik.ingress.kubernetes.io/router.entrypoints: web`.
- Service : ni `externalIPs`, ni `ExternalName`, ni NodePort, ni LoadBalancer.
- Volume : `storageClassName: tenant-local` écrit explicitement, 1 à 10 Gi. Secret : seulement en SealedSecret,
  portée strict.
- Types acceptés : ConfigMap, PersistentVolumeClaim, Service, ServiceAccount, Deployment, StatefulSet,
  HorizontalPodAutoscaler, CronJob, Job, SealedSecret, Ingress, PodDisruptionBudget.

## Préparer son application

- Écouter sur `0.0.0.0`, port supérieur à 1024 ; UID numérique (`USER 10001`), image `linux/amd64`.
- `/health` répond exactement `ok <tag>` (tag de l'image, `APP_VERSION` au build) et rien d'autre : en dev, ce chemin
  est public pour toute app, sans connexion, non journalisé par Access, en-têtes `Cf-Access-*`
  forgeables.
- N'écrire que dans un volume ou un `emptyDir` ; configuration par variables d'environnement ; journaux sur la sortie
  standard ; route de santé (`/health`) ; arrêt en moins de 30 s à `SIGTERM`.
- HTTPS terminé chez Cloudflare : l'app reçoit `X-Forwarded-Proto: http`. Pas de redirection vers `https` dans l'app
  (boucle) ; l'URL publique (`https://<app>.alson-dev.fr`, `https://<app>.alson-lab.fr`) se donne en
  configuration. IP du visiteur : `Cf-Connecting-Ip`.
- Cloudflare : 100 Mo par requête (`413`), réponse en 100 s au plus (`524`) : traitements longs dans un Job.
- Sortie vers Internet en 80 et 443 seulement : courriel par API HTTPS, pas en SMTP ; aucune app jointe par le réseau
  interne, même une autre app des mêmes membres.
- SQLite ou volume : une réplique, `strategy: Recreate`, migrations au démarrage. Un retour arrière d'image ne
  défait pas une migration : migrations compatibles avec la version précédente, sauvegarde avant une promotion en
  prod qui migre.
- Dépendances de l'app épinglées (fichier de verrouillage), leur écosystème ajouté à `.github/dependabot.yml`.
- Ni métriques ni alertes fournies : supervision externe de `https://<app>.alson-lab.fr/health`.
- Ressources : le modèle (100m, 64 Mi) ne suffit pas à une app Python ou Node (plutôt 100 à 500m, 128 à 512 Mi) ;
  `OOMKilled` = monter `limits.memory`, dans le quota du namespace.
- Essai local : `docker run --rm --platform linux/amd64 --user 10001 -p 8080:8080 <image>`.
- Valeur différente en dev et en prod : commune dans `base/`, la différence dans un patch par environnement
  (`dev/env.yaml` : Deployment, conteneur par son nom, `env`), déclaré dans `patches:` ; fusion par nom de variable.
- Dev derrière Access (connexion par navigateur) : ni app mobile, ni script, ni webhook externe n'atteint la dev ;
  aucun jeton de service Access fourni.
- Un seul hôte par app : front et API sur le même hôte, répartis par chemin dans un Ingress (`/`, `/api`), ou deux
  apps demandées à l'admin.

## Secrets : du chiffrement à l'app

Jamais de `Secret` en clair : un **SealedSecret par environnement**, chiffré avec le certificat public du cluster
visé (`.github/homelab/sealing-dev.pem`, `.github/homelab/sealing-prod.pem`, dans le dépôt), portée `strict`. Il ne se déchiffre que dans son
cluster, son namespace et sous son nom ; le cluster en fait un `Secret` ordinaire, lisible par les pods de l'app.

1. **Chiffrer.** La commande est lancée par un membre du projet, qui tape la valeur lui-même. L'assistant prépare
   la commande avec `…` à la place de la valeur : il ne demande jamais un secret, ne l'écrit dans aucun fichier et
   ne le fait passer par aucun message. `kubeseal --cert` travaille hors connexion.

   ```bash
   kubectl create secret generic <app>-cle -n <projet>-<app> \
     --from-literal=API_KEY='…' --dry-run=client -o yaml \
     | kubeseal --cert .github/homelab/sealing-dev.pem --scope strict --format yaml > deploy/<app>/dev/<app>-cle.sealed.yaml
   ```

   Même chose pour la prod, avec `.github/homelab/sealing-prod.pem`, la valeur de prod et `deploy/<app>/prod/<app>-cle.sealed.yaml`.
2. **Déclarer** chaque fichier dans `resources:` de `dev/kustomization.yaml` et de `prod/kustomization.yaml`.
3. **Passer à l'app**, dans le Deployment (dans `base/` si le Secret existe dans les deux environnements, sinon par
   un patch du seul environnement qui l'a) :

   ```yaml
   env:
     - name: API_KEY
       valueFrom:
         secretKeyRef:
           name: <app>-cle
           key: API_KEY
   ```

   Ou toutes les clés d'un coup : `envFrom: [{secretRef: {name: <app>-cle}}]`. Un Deployment qui cite un Secret
   absent de son environnement ne démarre pas (`CreateContainerConfigError`).
4. **Changer une valeur** : rechiffrer et remplacer le fichier. Une variable d'environnement n'est relue qu'au
   redémarrage du pod : relancer le Deployment (« Restart » dans Argo CD) après la fusion.

## Image privée

- Publique seulement si le code peut l'être (l'image contient le code, en clair pour Python ou Node) ; sinon
  privée, la cible pour du code non public. **livrer** avertit pour une image publique, et s'arrête avant
  la PR dev pour une image privée sans `imagePullSecrets`.
- Privée sur ghcr.io : compte machine (compte GitHub du projet, créé pour le cluster, pas pour une personne) en
  **Read** sur le seul paquet, jeton classique `read:packages` à expiration
  (pas de jeton *fine-grained*), créés par un membre du projet ; l'assistant ne manipule jamais le jeton.
- `./init.sh --registre <compte-machine>`, lancé par un membre (il tape le jeton et sa date d'expiration, sans
  écho), écrit le Secret `registre` scellé pour dev et pour prod, déclaré dans `resources:` des deux environnements,
  nommé dans `base/app.yaml` (`imagePullSecrets: [{name: registre}]`) ; autre registre que ghcr.io : même Secret, à
  la main.
- Jeton expiré : `ImagePullBackOff` ; nouveau jeton, puis relancer `./init.sh --registre` (date d'expiration en tête
  de `registre.sealed.yaml`).
- GitHub Free : 500 Mo de stockage et 1 Go de transfert par mois pour les images privées ; supprimer les anciennes
  versions, garder celles de `dev/` et `prod/`.

## Ne jamais

- Changer un nom d'hôte, un namespace ou un nom d'app : ils sont fixés par l'admin (`<app>.alson-dev.fr` en
  dev, `<app>.alson-lab.fr` en prod). Un autre nom est refusé.
- Ajouter une seconde app (un second dossier `deploy/<app>/`) : un projet, c'est un dépôt et une app. Une autre
  app = un autre projet, dans un nouveau dépôt créé depuis le modèle, ouvert par le guichet (README).
- Déposer une demande au guichet à la place d'un membre (`demarrer.sh`, `./init.sh` sans argument ou avec
  `--demande`), ni modifier ou commenter une demande : le guichet est un dépôt public, la demande est le geste
  d'un membre, et une demande modifiée ou commentée est refusée.
- Écrire un secret en clair, ni dans un fichier ni dans un message de commit.
- Modifier `.github/workflows/homelab.yml` : seule la PR Dependabot du kit y change le SHA de `uses:`, rien d'autre
  à recopier. Les workflows `tests.yml`, `livrer.yml`, `publier.yml`, `promouvoir.yml` et `fumee.yml` s'adaptent,
  en gardant leurs actions épinglées par SHA.
- Corriger à la main un fichier de `.github/` signalé par l'avertissement « Chaîne de livraison à mettre à jour »
  du check `homelab` : lancer la commande que donne l'avertissement (elle ne touche pas aux fichiers adaptés),
  relire `git diff`, ouvrir une PR.
- Pousser une image ou écrire `newTag` et `digest` à la main quand le workflow **livrer** existe.
- Fusionner une PR « prod: » ou publier une release sans validation d'un membre, ou faire fusionner la prod par un workflow.
- Poser un statut ou un check nommé `homelab / verifier` (API statuses ou checks, depuis un workflow ou un script) :
  ce check est une aide, pas une barrière ; les clusters refusent de toute façon ce qui sort des règles.
- Proposer un retour arrière autrement que par `main` : `git revert` de la PR, ou **promouvoir** avec une version
  publiée (jamais le retour arrière de l'interface d'Argo CD).
- Retirer ou renommer un PVC sans l'accord explicite d'un membre : ses données seraient perdues.

## Avant de proposer une PR

1. `kubectl kustomize deploy/<app>/dev` et `kubectl kustomize deploy/<app>/prod` : le rendu doit réussir. C'est
   exactement ce que chaque cluster recevra.
2. Un changement de `base/` part dans les deux clusters : le signaler dans la PR.
3. Après la PR, le check `homelab / verifier` doit être vert ; un refus cite la règle (voir la référence).

## Sources publiques (version à jour, étiquette v1 du kit)

Si ce fichier et ces sources se contredisent, les sources font foi.

- Kit (CI, règles, doc) : <https://github.com/aslon/homelab-tenant-kit>
  - Vue d'ensemble : <https://raw.githubusercontent.com/aslon/homelab-tenant-kit/v1/docs/vue-ensemble.md>
  - Usage courant : <https://raw.githubusercontent.com/aslon/homelab-tenant-kit/v1/docs/usage.md>
  - Règles et messages de refus : <https://raw.githubusercontent.com/aslon/homelab-tenant-kit/v1/docs/reference.md>
  - Règles exactes appliquées par les clusters :
    <https://raw.githubusercontent.com/aslon/homelab-tenant-kit/v1/regles/admission.yaml>
  - Types de ressources acceptés : <https://raw.githubusercontent.com/aslon/homelab-tenant-kit/v1/regles/types.txt>
  - Exemple accepté et exemple refusé par la CI : <https://github.com/aslon/homelab-tenant-kit/tree/v1/exemples>
- Modèle de dépôt (structure de référence de ce dépôt) : <https://github.com/aslon/homelab-tenant-template>
