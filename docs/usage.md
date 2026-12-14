# Usage courant (guide du kit, niveau 2)

Vous avez suivi le tutoriel du [modèle](https://github.com/aslon/homelab-tenant-template) et votre page tourne en dev.
Ce guide couvre le quotidien : comprendre ce qui se passe, livrer une version, passer en prod, gérer les secrets et
les accès. Les règles exactes, les quotas et le dépannage sont dans la [référence](reference.md).

Dans les exemples, `monprojet` est votre projet et `hello` son app. Chez vous, l'app porte le nom du projet
(`./init.sh photos` : dossier `deploy/photos/`, namespace `photos-photos`, adresse `photos.alson-lab.fr`) : lisez
`hello` comme ce nom.

| Je veux… | Aller à |
|---|---|
| Remplacer la page d'exemple par mon application | [Déployer votre propre application](#déployer-votre-propre-application) |
| Adapter mon app à la plateforme (port, proxy, réseau, surveillance) | [Préparer son application](#préparer-son-application) |
| Construire l'image et livrer sans geste manuel | [Construire et livrer avec GitHub Actions](#construire-et-livrer-avec-github-actions) |
| Déployer une nouvelle version | [Livrer une version](#livrer-une-version) |
| Passer en production | [Passer en production, la première fois](#passer-en-production-la-première-fois) |
| Voir les journaux de mon application | [Vos accès](#vos-accès) |
| Utiliser `kubectl` | [kubectl sur dev](#kubectl-sur-dev) |
| Configurer un secret | [Secrets](#secrets) |
| Ajouter une base de données | [Vos données](#vos-données), [exemple SQLite](#exemple--une-app-avec-une-base-sqlite) |
| Garder mon image privée | [Image publique ou privée](#image-publique-ou-privée) |
| Comprendre un refus ou une erreur | [Dépannage](reference.md#dépannage) |

## Comment ça marche

Le principe (GitOps) : **l'état souhaité est décrit dans git**. Vous ne poussez rien vers le cluster ; vous écrivez
dans un dépôt ce qui doit tourner, et Argo CD l'applique.

### Deux dépôts, deux rôles

| Dépôt | Contient | Qui y écrit | Ce qu'il produit |
|---|---|---|---|
| **Code** (`monprojet/hello`) | le code de l'app, son `Dockerfile` | les développeurs | une **image** (`ghcr.io/monprojet/hello:1.4.0@sha256:…`), construite par votre CI |
| **Déploiement** (`monprojet/monprojet-deploy`, créé depuis le modèle) | les manifests Kubernetes, et **quelle image** tourne dans chaque environnement | vous, ou votre CI par PR | ce que les clusters appliquent |

Le homelab ne lit **que le dépôt de déploiement**, et seulement sa branche `main`. Il ne voit jamais votre code.
Séparer les deux est la pratique recommandée par Argo CD : un commit de code ne change rien en production tant
qu'une PR du dépôt de déploiement ne l'y fait pas entrer (si votre CI fusionne elle-même les PR de **prod**, cette
garantie disparaît ; **livrer** ne fusionne que celles de dev, **publier** n'en fusionne aucune). L'historique de `main` est celui de l'**état voulu** ; ce qui a réellement tourné (livraison refusée,
pod en échec) se lit dans Argo CD.

### Branches : pour travailler, pas pour déployer

- Dans les deux dépôts, une branche sert à **préparer** un changement, relu par PR. Une branche n'est jamais
  déployée (pas d'environnement par branche).
- **`main` du dépôt de déploiement est l'état voulu des deux clusters.** Fusionner sur `main`, c'est déployer.
- Pas de branche `dev` ou `prod` : l'environnement est un **dossier**, pas une branche.

### Un dossier par environnement

<p align="center"><img src="images/dossiers.svg" alt="deploy/hello/base/ est commun aux deux clusters ; deploy/hello/dev/ est lu par le cluster dev (hello.alson-dev.fr) ; deploy/hello/prod/ par le cluster prod (hello.alson-lab.fr)." width="760"></p>

Chaque cluster ne lit que son dossier, et applique une fusion dans les 3 minutes environ :

| Fusion sur `main` qui modifie | Part en dev | Part en prod |
|---|---|---|
| `deploy/hello/dev/` | oui | non |
| `deploy/hello/prod/` | non | oui |
| `deploy/hello/base/` | oui | oui |

Les deux clusters sont identiques ; votre app y porte le même namespace, `monprojet-hello`. Un projet, c'est un
dépôt et une app : une autre app = un autre projet, dans un nouveau dépôt créé depuis le modèle.

Tout projet standard s'ouvre par le **guichet**, le premier comme les suivants : une ligne crée le dépôt, puis
`./init.sh` crée les clés de déploiement, les scelle et dépose la demande, que l'admin valide
([README du modèle](https://github.com/aslon/homelab-tenant-template#en-une-ligne-recommandé)). Le guichet est un dépôt public, et une demande modifiée ou
commentée après son dépôt est refusée : c'est vous qui lancez la commande, pas un assistant de code, et personne ne
touche à la demande ensuite. Avec d'autres membres, une prod réservée ou des besoins particuliers, `./init.sh` écrit
un fichier de demande, que vous envoyez à l'admin.

### Kustomize en 2 minutes

Chaque dossier contient un `kustomization.yaml`. Ce n'est pas une ressource Kubernetes : c'est la **recette** que suit
[Kustomize](https://kubectl.docs.kubernetes.io/references/kustomize/kustomization/), l'outil intégré à `kubectl`
et utilisé par Argo CD. Il dit quels fichiers prendre et comment les ajuster. Le cluster dev rend
`deploy/hello/dev/`, ce qui donne : `base/`, plus les réglages de `dev/`.

| Rubrique de `dev/kustomization.yaml` | Rôle |
|---|---|
| `resources:` | Fichiers ou dossiers à inclure (`../base`, `page.yaml`…) |
| `namespace:` | Namespace posé sur toutes les ressources (`monprojet-hello`) |
| `labels:` | Label ajouté partout (`team: monprojet`, exigé par le homelab) |
| `images:` | Image réelle : registre, `newTag`, `digest`. C'est ce qu'on change pour livrer une version. |
| `patches:` | Retouches propres à l'environnement (nom d'hôte, page différente…) |

**Règle** : une ressource (ConfigMap, Deployment…) vit dans **son propre fichier**, déclaré dans `resources:` ou
`patches:`. Jamais dans `kustomization.yaml` lui-même : l'éditeur le signale (« Property data is not allowed »),
et Kustomize le refuse (`invalid Kustomization: json: unknown field "data"`).

**Les patches** modifient une ressource de `base/` pour un seul environnement, sans la recopier. Le modèle en utilise
deux formes :

- **Un fichier partiel** (`- path: page.yaml`) : il reprend le `kind` et le `name` de la ressource visée, et seulement
  les champs à changer. Kustomize le fusionne avec la ressource de `base/` : les champs écrits remplacent ceux de
  `base/`, les autres restent. Pour une ConfigMap, chaque clé de `data` écrite remplace la sienne, les autres clés
  sont gardées.
- **Une liste d'opérations** (`target:` puis `patch:` avec `op`, `path`, `value`) : pour changer un champ précis,
  surtout dans une liste. Le modèle s'en sert pour le nom d'hôte de l'Ingress :

  ```yaml
  patches:
    - target:
        kind: Ingress
        name: hello                         # la ressource visée
      patch: |
        - op: replace                       # replace, add ou remove
          path: /spec/rules/0/host          # spec.rules[0].host
          value: hello.alson-dev.fr
  ```

  Le chemin suit la structure du YAML, et un nombre désigne un élément de liste à partir de 0. Un chemin qui
  n'existe pas fait échouer le rendu : `kubectl kustomize` le montre avant la PR.

Voir le résultat avant la PR, exactement ce que le cluster recevra :

```bash
kubectl kustomize deploy/hello/dev
kubectl kustomize deploy/hello/prod
```

**Exemple : une page différente en dev et en prod.** La page `hello-page` est définie dans `base/app.yaml`, donc
commune aux deux. Deux façons de la changer par environnement :

- **Remplacer la page de `base/` (patch)** : la ConfigMap reste dans `base/`. `dev/page.yaml` contient la même
  ConfigMap (même `name`) avec le texte de dev, déclarée dans `dev/kustomization.yaml` par `patches: - path: page.yaml`.
  Même chose dans `prod/`. Utile quand la page de `base/` sert de défaut.
- **Une page complète par environnement** : retirer la ConfigMap de `base/app.yaml`, puis mettre une ConfigMap complète
  dans `dev/page.yaml` et une dans `prod/page.yaml`, déclarées dans `resources:` (à côté de `../base`). Laisser la
  ConfigMap dans `base/` en plus la ferait exister deux fois : Kustomize refuse (« may not add resource with an
  already registered id »).

```yaml
# dev/page.yaml (même contenu dans les deux cas)
apiVersion: v1
kind: ConfigMap
metadata:
  name: hello-page
data:
  index.html: |
    <!doctype html>
    <html lang="fr"><meta charset="utf-8"><title>Hello</title>
    <h1>Bonjour depuis le homelab (dev)</h1>
    </html>
```

La page est montée sans `subPath` : après la fusion, le pod la voit en une minute environ, sans redémarrage.

### Isolation et suppression

- Chaque app a son namespace. On n'y entre que par son nom d'hôte public, et il ne parle à aucun autre namespace,
  même à ceux de vos autres apps.
- Un fichier retiré de `main` est retiré du cluster, sauf si vous videz tout le dossier (rien n'est supprimé, par
  sécurité).
- **Un volume (PVC) retiré de `main` est supprimé avec ses données**, sans retour possible. Pour l'empêcher,
  annotez chaque PVC qui porte des données : `argocd.argoproj.io/sync-options: Prune=false,Delete=false`.
  `Prune=false` : retiré du dépôt, il reste (l'Application passe « OutOfSync », c'est normal ; vous le supprimez à la
  main le jour voulu). `Delete=false` : il reste aussi quand l'Application elle-même est supprimée (départ du
  projet, retrait de l'app par l'admin). Les volumes ne sont pas sauvegardés non plus
  ([référence](reference.md#ce-que-le-homelab-ne-garantit-pas)).

### Vos données

Une base de données ou des fichiers persistants vivent dans un **volume** (PersistentVolumeClaim) de votre namespace,
déclaré dans git, un par environnement : les données de dev ne remontent jamais en prod. La classe `tenant-local` est
obligatoire et s'écrit explicitement :

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: donnees
  annotations:
    argocd.argoproj.io/sync-options: Prune=false,Delete=false # voir « Isolation et suppression »
spec:
  storageClassName: tenant-local  # obligatoire : sans elle, le volume est refusé
  accessModes: [ReadWriteOnce]
  resources:
    requests:
      storage: 2Gi                # c'est aussi la limite : au-delà, l'écriture échoue (disque plein)
```

- **Aucune sauvegarde par la plateforme.** Exportez vous-même, par exemple un CronJob qui lance `pg_dump` chaque nuit
  et envoie le fichier vers un stockage S3 à vous (la sortie HTTPS est ouverte). Testez la restauration.
- **Un seul serveur** : pas de réplication ; une panne du serveur arrête votre base jusqu'à son retour.
- **Disque plus lent sous gVisor** : convenable pour une petite base, pas pour une charge d'écriture intense. Sous
  gVisor, le cache d'écriture compte dans la **mémoire** du pod : une base ou un import qui écrit beaucoup a besoin
  d'une limite mémoire confortable, sinon le pod est tué (`OOMKilled`) avant d'avoir rempli son volume
  ([dépannage](reference.md#dépannage)).
- **Taille** : la taille demandée est une **limite dure**, posée par le noyau : votre app reçoit « disque plein » à
  ce niveau, sans toucher les autres projets. Un volume ne s'agrandit pas : prévoyez large, dans le
  [quota](reference.md#les-règles) (volumes de 1 à 10 Gi, 20 Gi par namespace).
- **Suppression** : sur cette plateforme, Argo CD supprime ce qui disparaît de `main` et le stockage efface les
  données d'un volume supprimé. Protégez chaque volume qui compte par l'annotation décrite ci-dessus.

### Exemple : une app avec une base SQLite

Cas le plus simple d'une app qui garde des données (Django, Rails, une petite API) : la base est un fichier sur le
volume. En plus du volume ci-dessus, quelques points dans le Deployment de `base/app.yaml` :

```yaml
spec:
  replicas: 1
  strategy:
    type: Recreate                # volume ReadWriteOnce et SQLite : un seul pod à la fois, l'ancien s'arrête d'abord
  template:
    spec:
      securityContext:
        runAsNonRoot: true
        runAsUser: 1000
        runAsGroup: 1000
        fsGroup: 1000             # le volume devient inscriptible par l'utilisateur de l'image
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: web
          image: hello
          resources:
            limits: {cpu: 500m, memory: 384Mi, ephemeral-storage: 256Mi}  # marge pour le cache d'écriture (gVisor)
          readinessProbe:
            httpGet:
              path: /health
              port: 8000
              httpHeaders:
                - name: Host        # la sonde arrive sur l'IP du pod : un framework qui filtre les hôtes
                  value: localhost  # (ALLOWED_HOSTS de Django) répondrait 400 ; localhost doit y figurer
          volumeMounts:
            - name: donnees
              mountPath: /data    # la base et tout fichier à garder
      volumes:
        - name: donnees
          persistentVolumeClaim:
            claimName: donnees
```

- **Les migrations** s'exécutent au démarrage du conteneur (commande de l'image), avant le serveur : avec `Recreate`,
  aucune autre version n'écrit en même temps.
- **Le premier compte d'administration** se crée à la main sur dev, une fois l'app démarrée :
  `kubectl exec -it -n monprojet-hello deploy/hello -- <commande de création>` ([kubectl sur dev](#kubectl-sur-dev)).
  En prod, où vous n'avez pas `kubectl`, prévoyez une variable lue au premier démarrage, alimentée par un
  [secret](#secrets).
- **HTTPS vu par l'app** : le TLS s'arrête chez Cloudflare, votre app reçoit du HTTP. Un framework qui contrôle
  l'origine des formulaires refuse alors la connexion (403 CSRF) : déclarez `https://<app>.alson-dev.fr` et
  `https://<app>.alson-lab.fr` comme origines de confiance (Django : `CSRF_TRUSTED_ORIGINS`, en plus
  d'`ALLOWED_HOSTS`).
- **Clé secrète du framework** : jamais dans l'image ni en clair dans `env:` ; un [secret](#secrets), ou un fichier
  généré au premier démarrage sur le volume.
- **Sauvegarde** : copiez la base par l'outil de SQLite (`sqlite3 /data/db.sqlite3 ".backup /tmp/copie"`), puis
  envoyez la copie vers votre stockage S3 ; jamais une copie brute du fichier pendant une écriture.

## Déployer votre propre application

Le modèle déploie une page nginx (remplacée en dev par l'app Python dès la première livraison de **livrer**, le
volume de la page restant monté tant que vous ne retirez pas sa ConfigMap). Pour mettre à sa place votre API FastAPI, votre app Node ou votre site Next.js,
vous changez quatre choses, toutes dans `deploy/hello/`. Faites-le dans une branche : la CI de la PR vous dira ce
qui serait refusé avant la fusion.

**1. L'image**, dans `dev/kustomization.yaml` (puis `prod/` quand vous promouvez) : votre registre, votre tag et le
digest affiché par votre CI de build. L'ordre est imposé : le digest n'existe qu'une fois l'image construite et
poussée, et la CI de ce dépôt refuse une image sans digest. Construisez donc d'abord l'image (pour `linux/amd64`, par
un utilisateur non root à UID numérique : `runAsNonRoot` refuse un nom d'utilisateur), puis ouvrez la PR.

```yaml
images:
  - name: hello                   # ne changez pas : c'est le nom écrit dans base/app.yaml
    newName: ghcr.io/monprojet/mon-api
    newTag: 0.1.0
    digest: sha256:<64 caractères hexadécimaux>
```

L'image doit être publique, ou privée avec un jeton : [Image publique ou privée](#image-publique-ou-privée).

**2. Le port**, dans `base/app.yaml`, à trois endroits qui doivent concorder : `containerPort`, le port de la
`readinessProbe` et le `targetPort` du Service. Votre app doit écouter sur un port supérieur à 1024 (par exemple
`8000` pour uvicorn, `3000` pour Node).

**3. La configuration**, dans `base/app.yaml` : retirez le ConfigMap `hello-page` et son volume (ils servent la page
d'exemple), ajoutez vos variables d'environnement, ajustez la sonde et les ressources.

```yaml
      containers:
        - name: web
          image: hello
          ports:
            - containerPort: 8000
          env:
            - name: LOG_LEVEL
              value: info
          readinessProbe:
            httpGet:
              path: /health        # une route qui répond 200 quand l'app est prête
              port: 8000
          resources:
            requests: {cpu: 50m, memory: 128Mi}
            limits: {cpu: 500m, memory: 256Mi, ephemeral-storage: 256Mi}
```

Une valeur sensible (mot de passe, clé d'API) ne va jamais dans `env:` en clair : voir [Secrets](#secrets). Si votre
app écrit des fichiers temporaires, montez un `emptyDir` avec `sizeLimit` ; des données à garder vont dans un
volume ([Vos données](#vos-données)).

**4. Vérifier qu'elle démarre** : fusionnez, puis regardez l'application dans Argo CD dev (état, événements,
journaux du pod), ou `kubectl logs` sur dev ([kubectl sur dev](#kubectl-sur-dev)). Un pod qui redémarre en boucle
vient le plus souvent d'un port qui ne concorde pas, d'une sonde sur une mauvaise route, d'une mémoire trop basse,
ou d'une image qui exige root ou un disque inscriptible.

Les règles exactes que doit respecter votre manifest sont dans la [référence](reference.md#les-règles).

### Image publique ou privée

Le cluster télécharge une image **publique** sans identifiant. Une image contient votre application entière : pour
Python, Node ou PHP, le **code source en clair**. Ne la publiez que si votre code pourrait l'être aussi ; sur GitHub,
la visibilité d'une image (*package*) se règle à part de celle du dépôt (page du paquet, *Package settings*). Aucune
image, publique ou privée, ne contient de secret : les secrets arrivent au démarrage ([Secrets](#secrets)).

**Laquelle choisir.** Publique si votre code peut l'être (dépôt public, logiciel libre) : c'est le plus simple.
Sinon, **privée** : c'est la cible pour tout code qui n'est pas public. Le workflow **livrer** du modèle avertit
pour une image publique (votre code est lisible), et **s'arrête avant la PR dev** pour une image privée sans jeton
déclaré (le cluster ne pourrait pas la télécharger) : dev garde sa version ; réglez l'image, puis relancez le run
(**Re-run all jobs**). Si ghcr.io ne répond pas, la visibilité n'est pas vérifiée et la livraison continue, avec un
avertissement.

Image **privée** : la plateforme ne fournit pas de registre ; vous gardez le vôtre et donnez au cluster un
identifiant en **lecture seule, limité à cette image** :

| Registre | Identifiant conseillé |
|---|---|
| `ghcr.io` | un **compte machine** GitHub, en lecture sur le seul paquet, avec un jeton classique `read:packages` à expiration (pas à pas ci-dessous). Un jeton de votre compte personnel lirait tous vos paquets et ceux de vos organisations |
| `quay.io` | un *robot account* en lecture sur le dépôt |
| `docker.io` | un jeton d'accès limité au dépôt, en lecture |

**Pas à pas pour `ghcr.io`** (une fois, puis à chaque expiration du jeton) :

1. **Le compte machine** : un compte GitHub ordinaire, créé pour un programme (ici, le cluster qui télécharge
   l'image) et non pour une personne. Il n'a accès qu'à ce que vous lui ouvrez, le seul paquet en lecture, alors
   qu'un jeton de votre compte lirait tous vos paquets ; il appartient au projet et survit au départ d'un membre ;
   s'il fuit, il ne permet que de télécharger cette image. Créez-le comme tout compte (par exemple
   `<projet>-lecture`), avec sa propre adresse de courriel et sa double authentification ; GitHub admet un compte
   machine par personne. Personne ne s'en sert au quotidien : seulement pour créer le jeton, puis le renouveler. Une
   GitHub App ne convient pas ici : ses jetons expirent au bout d'une heure.
2. **Le droit de lecture**, depuis le compte qui possède l'image : la page du paquet (profil ou organisation →
   **Packages** → `<app>`) → **Package settings** → **Manage access** → ajoutez le compte machine avec le rôle
   **Read**. Si la page affiche un accès hérité du dépôt (*Inherited access*), décochez « Inherit access from source
   repository » pour n'ouvrir que ce compte.
3. **Le jeton**, connecté en compte machine : **Settings → Developer settings → Personal access tokens → Tokens
   (classic) → Generate new token (classic)**, la seule case `read:packages`, une expiration (un an au plus). Notez la
   date : à l'expiration, plus aucun pod ne démarre (`ImagePullBackOff`). Les jetons *fine-grained* ne lisent pas
   ghcr.io.
4. **Le Secret scellé**, à la racine du dépôt, une fois l'image construite par un premier run **livrer**
   (`kubeseal` installé) :

   ```bash
   ./init.sh --registre <compte-machine>
   ```

   Il demande le jeton (rien ne s'affiche, il ne reste ni à l'écran ni dans l'historique) et sa date d'expiration,
   puis :
   - écrit `deploy/hello/dev/registre.sealed.yaml` et `deploy/hello/prod/registre.sealed.yaml`, scellés avec les
     certificats de `.github/homelab/`, la date d'expiration en tête ;
   - déclare `registre.sealed.yaml` dans `resources:` des deux `kustomization.yaml` ;
   - **le nomme dans le pod** : `imagePullSecrets` dans `deploy/hello/base/app.yaml`.

   Le jeton ne passe ni en argument d'une commande ni dans un fichier.
5. **Relisez `git diff`**, puis branche, PR, fusion ; relancez le run **livrer** arrêté (**Re-run all jobs**).

**Autre registre** (`quay.io`, `docker.io`) : le même Secret `registre`, à la main, une fois par environnement,
puis les mêmes déclarations (`resources:` des deux environnements, `imagePullSecrets` dans `base/app.yaml`) :

```bash
read -rs JETON   # collez le jeton, puis Entrée
kubectl create secret docker-registry registre -n monprojet-hello \
  --docker-server=quay.io --docker-username=<compte robot> --docker-password="$JETON" --dry-run=client -o yaml \
  | kubeseal --cert .github/homelab/sealing-dev.pem --scope strict --format yaml > deploy/hello/dev/registre.sealed.yaml
# puis la même commande avec .github/homelab/sealing-prod.pem et deploy/hello/prod/registre.sealed.yaml
unset JETON
```

Un autre projet ne peut pas lancer votre image, même déjà présente
sur le serveur : le serveur ne réutilise une image privée en cache que pour un pod qui présente vos identifiants, et
la redemande sinon au registre, qui refuse. Changer de jeton (rotation, expiration) : relancez
`./init.sh --registre <compte-machine>` (seuls les deux fichiers scellés changent), fusionnez ; l'image est retirée
une fois avec le nouveau jeton.

## Préparer son application

Ce que la plateforme attend de votre app, au-delà des règles du cluster. L'app d'exemple du modèle (`app/main.py`)
le fait déjà.

**L'app elle-même.**

- Elle écoute sur `0.0.0.0` (pas `127.0.0.1`) et sur un port supérieur à 1024 (8080 dans le modèle).
- Elle tourne sans root, sous un UID numérique (`USER 10001` dans le `Dockerfile`), dans une image `linux/amd64`.
- Elle n'écrit que dans un volume ou un `emptyDir` : le reste du système de fichiers du conteneur est perdu au
  redémarrage.
- Sa configuration passe par des variables d'environnement, ses secrets par un [SealedSecret](#secrets) ; ses
  journaux vont sur la sortie standard (c'est ce qu'Argo CD et `kubectl logs` affichent).
- Elle a une route de santé qui répond 200 quand elle est prête (`/health`), visée par la `readinessProbe`. Pour
  le [test de fumée](#construire-et-livrer-avec-github-actions), elle répond exactement `ok <tag>`, le tag de
  l'image (passé au build : `APP_VERSION` dans le `Dockerfile` du modèle), et rien d'autre : en dev, ce chemin est
  public (voir ci-dessous).
- Elle s'arrête en moins de 30 s quand elle reçoit `SIGTERM`.
- Elle tourne sous gVisor : essayez-la tôt en dev ; un refus d'appel système se lit dans les journaux du pod.
- Ses ressources suivent sa consommation réelle : les valeurs du modèle (100m de CPU, 64 Mi de mémoire) suffisent à
  la page d'exemple, pas à une app Python ou Node, qui en demande plutôt 100 à 500m et 128 à 512 Mi. Une mémoire trop
  basse se voit en `OOMKilled` dans Argo CD : montez `limits.memory` dans `base/app.yaml`, dans la limite du
  [quota](reference.md#les-règles) du namespace.
- Avant la PR, lancez l'image sur votre poste avec les mêmes contraintes :
  `docker run --rm --platform linux/amd64 --user 10001 -p 8080:8080 <image>` puis `http://localhost:8080/health`.

**Une valeur différente en dev et en prod** (l'URL publique, un niveau de journaux, une option) : la valeur commune
va dans `base/app.yaml`, celle qui diffère dans un patch de chaque environnement, par exemple `dev/env.yaml` :

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: hello
spec:
  template:
    spec:
      containers:
        - name: web               # le conteneur visé, par son nom
          env:
            - name: APP_URL
              value: https://hello.alson-dev.fr
```

Déclarez-le dans `dev/kustomization.yaml` (`patches:` → `- path: env.yaml`), et faites de même dans `prod/` avec
`https://hello.alson-lab.fr`. Les variables se fusionnent par nom avec celles de `base/` : une variable du patch
remplace celle de même nom, les autres restent.

**Derrière Cloudflare et Traefik.**

- Le HTTPS se termine chez Cloudflare : votre app reçoit du HTTP, avec `X-Forwarded-Proto: http`, car Traefik ne
  fait pas confiance aux en-têtes reçus. Ne redirigez donc pas vous-même vers `https` (boucle de redirections) :
  donnez à l'app son **URL publique** en configuration (`https://<app>.alson-dev.fr` en dev,
  `https://<app>.alson-lab.fr` en prod) pour ses liens, ses redirections de connexion et ses cookies `Secure`.
- L'adresse IP du visiteur est dans l'en-tête `Cf-Connecting-Ip` ; `X-Forwarded-For` ne contient qu'une adresse
  interne.
- Cloudflare limite une requête à 100 Mo (refus `413`) et attend la réponse 100 s au plus (erreur `524`) : découpez
  les gros envois, et confiez les traitements longs à un Job ou à une tâche de fond. Les WebSocket passent.
- En dev, Access demande une connexion par navigateur avant chaque visite : une app mobile, un script ou un webhook
  externe (paiement, GitHub…) n'atteint pas votre app de dev. Testez ces appels contre la prod, ou parlez-en à
  l'admin (aucun jeton de service Access n'est fourni aujourd'hui).
- Un seul nom d'hôte par app : un front et son API partagent l'hôte et se répartissent par chemin (`/` vers le
  Service du front, `/api` vers celui de l'API, dans le même Ingress), ou deviennent deux apps, demandées à l'admin.

**Le réseau sortant.** Seuls les ports 80 et 443 sortent vers Internet (autres ports sur demande à l'admin) :

- un courriel s'envoie par l'API HTTPS d'un service d'envoi, pas en SMTP (25, 587) ;
- une base de données externe (5432, 3306…) demande l'ouverture de son port ;
- une app n'en joint aucune autre par le réseau interne, même une autre des vôtres : elle passe par son URL publique
  (une app de dev, protégée par Access, n'est pas joignable ainsi).

**Les données.** Une base SQLite ou un volume demande une seule réplique et `strategy: Recreate`, et les
migrations se lancent au démarrage : voir l'[exemple SQLite](#exemple--une-app-avec-une-base-sqlite). La sauvegarde
est à votre charge ([vos données](#vos-données)). Revenir à l'image précédente (`git revert`) ne défait pas une migration : écrivez des
migrations que la version précédente supporte (ajouter une colonne, puis retirer l'ancienne dans une livraison
suivante), et sauvegardez avant toute promotion en prod qui migre.

**Surveiller sa production.** Vous voyez les journaux des pods en cours d'exécution, ni métriques ni alertes : un
pod redémarré a perdu les siens. Faites surveiller la route de santé de la prod (`https://<app>.alson-lab.fr/health`)
par un service de supervision externe, et envoyez vos journaux à un service externe (en HTTPS) si vous devez les
garder.

## Construire et livrer avec GitHub Actions

Le modèle de dépôt livre la chaîne complète, de `app/` à la prod (README du modèle, étapes 4 à 6) :

<p align="center"><img src="images/version.svg" alt="Vous : PR de code, tests, fusion. Automatique (livrer) : tests, build, PR dev fusionnée sur checks verts, fumée de dev, brouillon de version. Vous : publier la version, lien « Mettre en prod » (numéro modifiable). Automatique (publier) : vérification, PR prod avec la même image. Vous : la fusionner = valider ; la fumée prod se relance dans le run publier, puis ✅ et badge Latest. Retour arrière : git revert ou promouvoir une ancienne version." width="760"></p>

- **livrer** (`.github/workflows/livrer.yml`), à chaque push sur `main` qui touche `app/`, la livraison en dev :
  **tests** (de l'app, sur le code fusionné) ; **build** (image `linux/amd64` poussée sur `ghcr.io/<compte en
  minuscules>/<app>:sha-<12 premiers caractères du commit>`) ; **dev** (PR qui écrit ce tag et son digest dans
  `deploy/<app>/dev/kustomization.yaml`) ; **approbation** (la CI de cette PR, voir plus bas) ; **fusion** (par le
  workflow, dès que ses checks sont verts : déploiement continu en dev) ; **fumée dev** (`/health` répond `ok <tag>` ; réussie, elle pose le statut « dev » vert sur le commit, la
  preuve que **publier** lira) ; **version proposée** (le brouillon de release, ci-dessous).
  Run vert = dev livrée et vérifiée, rien d'autre. Une étape rouge arrête le pipeline : aucune version proposée.
  **Dev non vérifiable** (`/health` de dev demande une connexion : anormal, prévenez l'admin) : aucune version non plus,
  avertissement « Version non proposée » ; vérifiez dev, puis **promouvoir**. Fumée de dev en échec : la PR « dev: » est
  déjà fusionnée, dev garde cette version ; corrigez par une nouvelle livraison ou un `git revert`.
- **Les versions** : une release GitHub = un tag Git (`v1.4.1`, nom fixe d'un commit) + une page dans l'onglet
  **Releases** (titre, notes, date). Numéro en version sémantique `MAJEUR.MINEUR.CORRECTIF` : correction sans
  changement visible (`1.4.0 → 1.4.1`), fonctionnalité compatible (`→ 1.5.0`), rupture (`→ 2.0.0`). Après chaque
  livraison vérifiée, **livrer** tient à jour **un seul brouillon** (visible des seuls membres avec l'écriture) : il
  vise le commit dont l'image tourne en dev, ses notes listent les PR fusionnées depuis la dernière version (générées
  par GitHub ; `.github/release.yml` les classe, Dépendances puis Changements, et écarte les PR de livraison,
  étiquetées `livraison` par les workflows), son numéro est la dernière version + 1 sur la
  correction (`v1.0.0` au départ). Un numéro changé à la main dans le brouillon est gardé aux livraisons suivantes.
  Tout ce qui part en dev n'a pas à partir en prod : publiez quand dev vous convient (**Releases** → le brouillon →
  **Publish release** ; lien direct en tête du résumé du run **livrer**, « Mettre en prod » ; ou
  `gh release edit <version> --draft=false`). Le badge **Latest** des Releases (colonne de droite du dépôt) désigne la
  version en prod : **publier** le laisse sur celle qui y tourne jusqu'à la fumée prod de la nouvelle. Après un
  `git revert` ou un **promouvoir**, l'état affiché dans **Releases** (✅, Latest) peut rester sur la version
  défaite : **Deployments → prod** fait foi.
- **publier** (`.github/workflows/publier.yml`), à la publication d'une release, sur un graphe : **vérification**
  (numéro `vX.Y.Z`, l'image `sha-<12>` du commit de la release existe, c'est celle de dev, même digest, et ce commit
  porte le statut « dev » vert ; sinon la release redevient brouillon et son tag est supprimé, avec l'erreur
  « Version … refusée » ; si GitHub ou le registre ne répondent pas, « Vérification … impossible » : rien n'est défait,
  relancez le run ; la version devient aussi un second nom de l'image, `<app>:v1.4.1`, même digest) ; **PR prod
  ouverte** (« prod: <app> sha-… (v1.4.1) », même image, notes de version en lien, jamais fusionnée par le
  workflow) ; **fumée prod** (sautée au premier passage ; à la fusion de la PR, **fumee** la relance dans ce même
  run, 30 jours au plus). **Valider la prod, c'est relire et fusionner cette PR** : l'approbation reste dans Git.
  `deploy/<app>/prod/` garde `sha-…@digest` (l'identité de l'image, celle que `/health` annonce) ; la version se lit
  dans le titre de la PR, la release, le statut du commit et Deployments. En attente de validation : statut « prod »
  jaune sur le commit de la version et « ⏳ Prod : à valider » en tête des notes ; après la fumée : vert et « ✅ En prod
  depuis le … » (rouge et « ❌ » si elle échoue), et le résultat est commenté sur la PR prod : la personne qui l'a
  fusionnée est prévenue. Relancer le run en entier (**Re-run all jobs**) est sans danger : une version déjà passée
  par **publier** n'est jamais dépubliée, et la fumée prod est rejouée pour de vrai.
- **tests** (`.github/workflows/tests.yml`), sur chaque PR qui touche `app/` : les tests de l'app avant la fusion
  (check `tests / app`, bilan dans le résumé du run, par `.github/scripts/tests.sh` : à adapter pour un autre
  langage). Ne le rendez pas obligatoire : il ne tourne pas sur les autres PR, qui resteraient
  bloquées en attente.
- **Relancer une livraison** : **Re-run** du run, ou **Actions → livrer → Run workflow** (depuis `main` seulement). L'image d'un commit déjà
  poussée est reprise (même digest), jamais reconstruite ; image déjà en place : notice « Rien à livrer », aucune
  PR ; PR encore ouverte d'une tentative en échec : reprise. Un run plus ancien que ce qui tourne en dev est refusé
  (« Commit plus ancien que dev ») : dev ne recule que par `git revert`. Les livraisons passent une à la fois ; une livraison en attente remplacée par une plus récente est annulée
  (run gris, normal). Même chose pour **publier** : deux releases publiées coup sur coup, celle du milieu reste
  sans PR prod. Chaque PR de livraison vient de la branche
  `livraison/<app>-<env>-<tag>-<8 caractères du digest>` et ne change que `deploy/<app>/<env>/kustomization.yaml`.
- **promouvoir** (`.github/workflows/promouvoir.yml`), lancé à la main (Actions → Run workflow), hors release : sans
  version, la PR « prod: » de ce qui est en dev ; avec une version publiée (`v1.4.0`), la PR qui remet son image en
  prod (**retour arrière**). Fusionner cette PR déploie en prod ; **fumee** la vérifie.
- **Qui ouvre les PR de livraison** : le jeton par défaut des workflows (`GITHUB_TOKEN`). GitHub met alors la CI de
  la PR (le check `homelab / verifier`) **en attente d'approbation**. Le job **approuver**, seul à porter
  `actions: write`, approuve ce run-là et aucun autre (`.github/scripts/approuver.sh`) : même commit, même branche,
  workflow `homelab.yml`, ouvert par le bot des workflows, venu de votre dépôt. Puis **livrer** fusionne la PR « dev: »
  sur ce même commit ; la PR « prod: » reste à fusionner par vous. Réglage du dépôt requis : **Settings → Actions →
  General → Workflow permissions → Allow GitHub Actions to create and approve pull requests** (README du modèle,
  étape 1). Une fusion faite par le workflow ne relance pas **fumee** : **livrer** vérifie dev lui-même. Cette
  approbation par le workflow n'est pas décrite par la doc GitHub : si GitHub la ferme, les livraisons s'arrêtent
  à « Approbation refusée par GitHub », et le repli est une GitHub App ([ci-dessous](#livrer-avec-une-github-app)).
- Une nouvelle PR « dev: … » ferme les PR « dev: … » encore ouvertes (commentaire « Remplacée par … ») : une
  ancienne PR fusionnée après la nouvelle ramènerait une ancienne image. Même chose pour « prod: … ».
- **Dépendances de l'app** : épinglez-les dans un fichier de verrouillage (`requirements.txt` avec versions exactes,
  `uv.lock`, `package-lock.json`) et ajoutez leur écosystème (`pip`, `npm`…) au `.github/dependabot.yml`, comme
  l'image de base (`docker`, déjà là). Une PR Dependabot de ces écosystèmes touche `app/` : sa fusion relance tout
  **livrer**, jusqu'au brouillon de version (celles de `github-actions` ne touchent pas `app/` et ne livrent rien).
- **Image privée sur un compte GitHub Free** : 500 Mo de stockage et 1 Go de transfert par mois hors Actions
  (téléchargements du cluster compris) ; au-delà, GitHub facture ou refuse. Chaque build ajoute une version (environ
  50 Mo pour l'exemple) : supprimez les anciennes (page du paquet → **Package settings** → versions), en gardant
  celles de `dev/` et `prod/`. Une image publique n'a pas ces limites.
- **fumee** (`.github/workflows/fumee.yml`), après chaque fusion qui touche `deploy/<app>/dev`, `prod` ou
  `base` : attend que `/health` de l'environnement touché réponde `ok <tag>` (le tag de son
  `kustomization.yaml`), 6 minutes au plus. Échec = la version livrée ne tourne pas : voir Argo CD. Il couvre
  aussi la prod et les changements faits à la main. Un environnement qui sert encore la page d'exemple du modèle
  (elle n'a pas de `/health`) n'est pas vérifié : notice « Page d'exemple, pas de test de fumée », sans échec ; le
  test commence à la première livraison. Ce qu'un autre run vérifie n'est pas refait : dev quand le run
  **livrer** de cette image est en cours, prod quand **publier** a ouvert la PR de cette version (il relance la fumée
  prod de ce run au lieu de la faire lui-même). Le tri se fait sur le tag déployé, pas sur le titre du commit : squash
  ou « merge commit », PR fusionnée par le workflow ou à la main, le résultat est le même. Lancement à la main : Actions → fumee → Run workflow ; à couper : variable de dépôt
  `HOMELAB_FUMEE` = `off` (par exemple tant que votre app n'a pas de `/health`).
- **Suivre les environnements** : chaque fumée enregistre un déploiement de l'environnement GitHub `dev` ou `prod`,
  réussi ou en échec (un test sauté compte comme réussi) : page d'accueil du dépôt → **Deployments** (version
  active, historique, lien de l'app), et **Releases** (les versions, l'état de leur prod). Graphes : **livrer**
  (tests, build, dev, fumée dev, version proposée) et **publier** (vérification, PR prod, fumée prod) ; sous chacun,
  un seul résumé (`.github/scripts/resume.sh`) dans l'ordre de lecture : ce qu'il y a à faire (version à publier,
  PR prod à fusionner), tests (réussis, sautés, en échec), fumées et liens, image en dernier.
  N'ajoutez pas d'approbation obligatoire à ces environnements : la validation de la prod est la fusion de sa PR,
  et une règle bloquerait la fumée.
- **En dev, `/health` répond sans connexion**, pour toute app : c'est le **seul chemin exact** ouvert (GET et HEAD
  sans paramètres ; tout le reste de l'app reste derrière Access). En prod, le test tourne d'office (app publique),
  sauf pour une app protégée par Access (`access: true`), sautée sans échec (✅ dans **Releases** veut alors dire
  déployée, pas vérifiée). Ce chemin est public et non journalisé par
  Access : il ne renvoie qu'un statut et la version, jamais une donnée ; les en-têtes `Cf-Access-*` y sont
  forgeables, ne vous y fiez pas.
- La première image poussée est **privée** sur ghcr.io : passez-la en publique si votre code peut l'être, sinon
  gardez-la privée avec un jeton scellé ([image publique ou privée](#image-publique-ou-privée)). **livrer**
  avertit si l'image est publique, et s'arrête avant la PR dev si elle est privée sans `imagePullSecrets` dans
  `deploy/<app>/`.

Mettre le code dans le dépôt de déploiement est une **simplification pour la prise en main**. La cible, ce sont
[deux dépôts](#deux-dépôts-deux-rôles) : `app/`, son `Dockerfile` et `livrer.yml` vont dans le dépôt de code ;
il faut alors une [GitHub App](#livrer-avec-une-github-app) (le `GITHUB_TOKEN` du dépôt de code n'écrit pas dans le
dépôt de déploiement), installée sur les deux dépôts, et l'étape du jeton nomme le dépôt de déploiement
(`repositories: <projet>-deploy` dans `actions/create-github-app-token`). `livrer.yml` est alors à adapter : checkout
du dépôt de déploiement (avec le jeton de l'App), `GH_REPO=<propriétaire>/<projet>-deploy` pour `gh`, jeton de l'App
aussi pour lire les checks (`GH_TOKEN_LECTURE` : le `GITHUB_TOKEN` du dépôt de code ne voit pas ceux de l'autre
dépôt), et la fumée de dev lit `deploy/` dans ce checkout. Les releases vivent alors dans le dépôt de code (là où
tourne **livrer** et son brouillon) : `publier.yml` et `verifier-version.sh` y vont aussi et ouvrent la PR prod sur le
dépôt de déploiement, comme **livrer** pour dev (à adapter : runs de **livrer** et image lus dans le dépôt de code,
`deploy/` dans le checkout du dépôt de déploiement). `promouvoir.yml`, `fumee.yml` et leurs scripts restent dans le
dépôt de déploiement.

### Livrer avec une GitHub App

Le repli, si l'approbation par le workflow ne marche plus (« Approbation refusée par GitHub », « Aucun run à
approuver » malgré le réglage du dépôt), et la voie à deux dépôts. Avec une GitHub App, les PR de livraison
lancent leur CI d'elles-mêmes : le job **approuver** n'a rien à faire. Les workflows prennent ce chemin dès que la
variable `HOMELAB_APP_CLIENT_ID` existe.

1. **Settings → Developer settings → GitHub Apps → New GitHub App**, sur le compte ou l'organisation qui possède le
   dépôt : nom `<projet>-livraison` (unique sur GitHub, ajoutez un suffixe si besoin), Homepage URL = l'adresse du
   dépôt, **Webhook : décochez « Active »**. Permissions du dépôt : **Contents** et **Pull requests** en « Read and
   write », rien d'autre. « Only on this account ». Créez.
2. Notez le **Client ID** (`Iv23…`, page General), puis **Credentials → Key pairs → New key** : le fichier
   `<projet>-livraison.<date>.private-key.pem` se télécharge **une seule fois**. Perdu ? Créez-en une autre et
   supprimez l'ancienne.
3. **Install App** → votre compte ou organisation → **Install** → « Only select repositories » → ce dépôt. Sans
   installation, **livrer** échoue à l'étape « Jeton de la GitHub App » avec `Not Found`.
4. Dans le dépôt, **Settings → Secrets and variables → Actions** : variable `HOMELAB_APP_CLIENT_ID` (le Client ID),
   secret `HOMELAB_APP_PRIVATE_KEY` (tout le contenu du `.pem`), par exemple
   `gh secret set HOMELAB_APP_PRIVATE_KEY < ~/Downloads/<projet>-livraison.<date>.private-key.pem`. Puis supprimez
   le `.pem`.

Pour revenir à l'approbation : supprimez la variable `HOMELAB_APP_CLIENT_ID` (et l'App si plus rien ne s'en sert).

## Livrer une version

1. **Code** : branche, PR, fusion. Votre CI construit l'image et la pousse sur votre registre.
2. **Dev** : une PR change `newTag` **et** `digest` dans `deploy/hello/dev/kustomization.yaml`. Fusionnée, elle part
   en dev ; la prod ne bouge pas. Vérifiez sur `https://hello.alson-dev.fr` et dans Argo CD dev.
3. **Prod** : une PR recopie **les mêmes** `newTag` et `digest` dans `prod/` : on promeut l'image testée, on ne
   reconstruit pas. Relue, fusionnée, elle part en production sans autre geste.
4. **Retour arrière** : `git revert` de la PR, fusion. La prod revient à la version précédente (les manifests et
   l'image, pas les données).

L'image s'écrit toujours avec son **digest** : sans lui, le cluster la refuse. Un tag se déplace, le digest désigne
un contenu précis, à l'octet près : celui que vous avez testé. Avec le modèle, les étapes 1 et 2 sont automatiques et l'étape 3 vous
est proposée : voir [Construire et livrer avec GitHub Actions](#construire-et-livrer-avec-github-actions).

```yaml
images:
  - name: hello                   # le nom écrit dans base/app.yaml
    newName: ghcr.io/monprojet/hello
    newTag: 1.4.0                 # tag facultatif, conseillé pour la lisibilité ; jamais latest
    digest: sha256:<64 caractères hexadécimaux>
```

### Protéger `main`

Protégez `main` du dépôt de déploiement : c'est votre seul contrôle avant la production, et le homelab ne le
vérifie pas. **Settings → Rules → Rulesets**, une règle sur `main` (au clic près : README du modèle, étape 3) :

- PR obligatoire, **sans approbation obligatoire** : elle bloquerait la fusion automatique des PR « dev: » par
  **livrer** (« Fusion impossible »). La relecture de la prod, c'est la fusion de sa PR par un membre ; à plusieurs,
  convenez que l'auteur d'un changement ne fusionne pas lui-même la PR « prod: » qui le livre ; les releases demandent
  l'écriture sur le dépôt, comme la fusion ;
- « Require status checks to pass » avec `homelab / verifier`, le nom exact affiché sous une PR (il n'apparaît dans
  la liste qu'après avoir tourné une fois) ;
- ni suppression ni force-push.

Ce check est **une aide, pas une barrière** : un workflow de votre dépôt pourrait le poser lui-même. Ne posez jamais
de statut ni de check nommé `homelab / verifier` (API statuses ou checks) ; les clusters refusent de toute façon ce
qui sort des règles. Une approbation obligatoire sur `main` ne protège pas non plus contre vos propres workflows.

Les règles ne s'appliquent que sur un dépôt public, ou privé sur un plan GitHub payant (GitHub Pro suffit) : sur un
dépôt privé d'un compte gratuit, GitHub refuse même de les enregistrer (erreur 403, « Upgrade to GitHub Pro »). Pour vérifier :
`gh api repos/<propriétaire>/<dépôt>/rules/branches/main` ; une liste vide, `[]`, veut dire aucune règle.

### Changer la structure : `base/`

`base/` est commun : une modification y part **dans les deux clusters à la fois**. Pour un changement de structure
(variable, port, nouvelle ressource), faites-le d'abord dans `dev/` (un patch), puis remontez-le dans `base/` une
fois validé. Une PR qui touche `base/` doit montrer ce qui change **dans les deux rendus** : le résumé de la CI le
montre ; à la main, comparez `kubectl kustomize deploy/hello/dev` et `kubectl kustomize deploy/hello/prod` avec
ceux de `main`.

## La CI à chaque PR

Le check `homelab / verifier` (workflow du [kit](https://github.com/aslon/homelab-tenant-kit), déjà branché par le
modèle) rejoue **les règles réelles des clusters** dans un cluster jetable, sans rien déployer ni demander de secret.

- En ~40 s, il dit `OK hello/dev` ou `REFUS hello/dev : <message du cluster>`, et son résumé montre ce que la PR
  change dans chaque rendu, dev et prod. Un refus se corrige avec la [table des règles](reference.md#les-règles).
- Le kit est épinglé par SHA dans `.github/workflows/homelab.yml`, à la ligne `uses:` ; Dependabot propose chaque
  nouvelle version. Les règles, elles, sont toujours les règles courantes du homelab.
- **Vert ne veut pas dire admis** : la CI suppose les valeurs par défaut de votre projet (une app par dossier,
  exposée en `<app>.alson-dev.fr` et `<app>.alson-lab.fr`) et ne voit ni la compatibilité gVisor de votre image
  ni le déchiffrement de vos SealedSecret. Argo CD reste le juge ; un écart entre les deux, signalez-le à l'admin.
- **Assistant de code** (Claude Code, Codex, Cursor, Zed…) : `AGENTS.md`, à la racine du dépôt, lui donne le
  contexte et les règles du homelab ; `CLAUDE.md` l'importe. Il vient du kit : ne le modifiez pas, ajoutez vos
  propres consignes dans `CLAUDE.md`. La CI avertit, sans échouer, s'il manque ou ne correspond plus à la version du
  kit, avec la commande pour le mettre à jour.
- **Chaîne de livraison** (les workflows et scripts de `.github/`, venus du modèle) : la CI avertit de la même
  façon quand certains de vos fichiers sont une ancienne version de ceux du modèle. Un fichier que vous avez adapté
  n'est ni signalé ni touché.

### Mettre à jour la CI (PR Dependabot)

À chaque nouvelle version du kit, Dependabot ouvre une PR qui change le SHA de `uses:` dans
`.github/workflows/homelab.yml`. Rien d'autre à modifier : fusionnez-la quand elle est verte.

Si le check `homelab / verifier` affiche ensuite l'avertissement « Chaîne de livraison à mettre à jour », le modèle
a changé depuis votre copie. Sur une nouvelle branche, à la racine du dépôt, lancez la commande que donne
l'avertissement, de cette forme :

```bash
curl -fsSL https://raw.githubusercontent.com/aslon/homelab-tenant-kit/<sha>/modele.sh | bash -s -- maj <sha>
```

Elle remplace les fichiers en retard par ceux du modèle, à vos noms de projet et d'app, en gardant vos versions
d'actions ; elle ajoute ceux qui manquent, et ne commite rien. Relisez `git diff`, puis ouvrez une PR. Un fichier
que vous avez adapté (`tests.sh` pour un autre langage, par exemple) n'est pas touché : le journal du check le
nomme, à vous d'y reporter ce qui a changé dans le modèle. `--tout`, en fin de commande, le remplace aussi.

## Passer en production, la première fois

`deploy/hello/prod/` existe dès le modèle, avec la même image qu'en dev, et **l'admin ouvre la prod en même temps que
dev**, à l'arrivée de votre projet : rien à demander. `https://hello.alson-lab.fr` affiche la page d'exemple dès votre
première fusion, puis ce que vous y mettez en fusionnant une PR « prod: ».

Vérifiez : `curl -s https://hello.alson-lab.fr` rend la page, et Argo CD prod montre `monprojet-hello` Synced et
Healthy. Une sonde de l'admin surveille l'hôte.

Restent à demander à l'admin : la prod d'une app ajoutée plus tard, et la protection d'une app de prod par Access.

En prod, votre hôte est **ouvert à tout Internet**, sauf si vous avez demandé Access : votre app porte sa propre
authentification.

## Vos accès

Une seule identité : votre **compte GitHub**, déclaré à l'admin. Cloudflare Access, devant chaque adresse, vous
envoie vers **Authentik** (le service d'identité du homelab), qui vous connecte par GitHub puis demande sa propre
double authentification.

| | Adresse | Ce que vous pouvez faire |
|---|---|---|
| Votre app en dev | `https://hello.alson-dev.fr` | La voir, comme toute personne admise sur le homelab (Access) : aucune donnée réelle en dev |
| Votre app en prod | `https://hello.alson-lab.fr` | Publique, sauf si vous avez demandé Access |
| Argo CD dev | `https://argocd-dev.alson-lab.fr` | Vos Applications seulement : état, journaux, relance d'un Deployment, synchronisation |
| Argo CD prod | `https://argocd.alson-lab.fr` | Vos Applications seulement : état, journaux, relance ; pas de synchronisation (la fusion sur `main` suffit) |
| API de dev | `kubectl` par tunnel, ci-dessous | Lecture et `exec` dans vos namespaces |

Première connexion :

1. Ouvrez l'adresse. Cloudflare Access propose deux boutons : choisissez **« Authentik »** (« Google » est réservé
   aux admins). Connectez-vous avec votre compte **GitHub** (celui déclaré à l'admin ; un autre est refusé).
   Authentik demande ensuite **sa propre double authentification**, à chaque connexion : à la première, il vous fait
   enregistrer une application TOTP (Google Authenticator, 1Password…) ou une clé de sécurité (WebAuthn). La session
   Access dure 8 h.

   Le plus simple : une **passkey sur GitHub** (Settings → Password and authentication → Passkeys) et **WebAuthn**
   (Touch ID, Face ID, Windows Hello ou clé USB) comme appareil Authentik. Chaque étape devient un geste, sans code à
   taper. Au quotidien, tant que votre session GitHub est ouverte dans le navigateur, GitHub passe sans rien
   demander, et Authentik ne revient qu'à l'expiration de la session Access : une double authentification par jour
   environ, par cluster.
2. Dans Argo CD, cliquez ensuite sur **« Log in via Authentik »**. En prod, la session ouverte à l'étape 1 suffit
   souvent. En dev, Argo CD a son propre Authentik (celui du cluster dev) : GitHub et double authentification une
   seconde fois, avec un second appareil enregistré à la première connexion.
3. Vous ne voyez que les Applications de votre projet, `monprojet-<app>`. Une Application s'ouvre sur ses
   ressources ; un pod donne ses journaux (onglet « Logs ») ; un Deployment se relance par « Restart ». En dev,
   « Sync » applique tout de suite le dernier commit de `main` au lieu d'attendre (3 minutes au plus).

### kubectl sur dev

En dev seulement, `kubectl` lit vos namespaces depuis votre poste : pods, journaux, événements, et `exec` dans un
conteneur. Il ne permet pas de modifier les ressources Kubernetes (le déploiement reste la fusion sur `main`) ;
`exec` exécute toutefois des commandes dans vos conteneurs de dev, y compris des commandes qui modifient leurs
fichiers ou leurs données. La prod n'a pas d'accès `kubectl`.

**Une fois** : installez `cloudflared` et le greffon kubelogin (`kubectl oidc-login`), puis prenez le fichier
`homelab-dev-<projet>.yaml` remis par l'admin à votre arrivée (il ne contient aucun secret ; perdu, redemandez-le).

```bash
brew install cloudflared int128/kubelogin/kubelogin     # macOS ; ailleurs : cloudflared + « kubectl krew install oidc-login »
```

Attention : la formule `kubelogin` seule de Homebrew est l'outil d'Azure, pas celui-ci.

**À chaque séance** :

1. Ouvrez le tunnel dans un terminal, et laissez-le tourner :

   ```bash
   cloudflared access tcp --hostname kube-dev.alson-lab.fr --url 127.0.0.1:16443
   ```

   Le port 16443 évite celui d'un cluster local (6443). S'il est pris aussi, choisissez-en un autre, ici et dans la
   ligne `server:` du fichier.

   Le navigateur s'ouvre sur Cloudflare Access à la **première connexion** (donc au premier appel de l'étape 2, pas
   au lancement) ; tant que vous n'êtes pas passé, l'appel attend et peut afficher `TLS handshake timeout` ou
   `context deadline exceeded` avant de réussir. Sur la page, choisissez **« Authentik »**, comme pour vos autres adresses.
2. Dans un autre terminal :

   ```bash
   export KUBECONFIG=~/homelab-dev-<projet>.yaml
   kubectl get pods
   ```

   Au premier appel, le navigateur s'ouvre une seconde fois, sur l'Authentik de **dev** (GitHub et double
   authentification, comme pour Argo CD dev). Le jeton dure 10 minutes et se renouvelle seul pendant 8 h ; il est
   gardé dans le trousseau du poste. Le port local 8000 (ou 18000) doit être libre pendant cette connexion.

| Permis, dans vos namespaces `<projet>-<app>` | Refusé |
|---|---|
| `get`, `describe`, `logs`, `events` sur pods, Deployments, Services, Ingress, Jobs, PVC, ConfigMaps, SealedSecrets | lire un Secret en clair |
| `kubectl exec` dans un conteneur (s'il contient un shell) | créer, modifier, supprimer, `scale`, `rollout restart` (passez par git, ou « Restart » dans Argo CD) |
| | `kubectl port-forward` (non autorisé sur cette plateforme : testez par l'adresse `<app>-dev`) |
| | les autres namespaces, `get namespaces`, les nœuds, la prod |

#### Vérifier sans navigateur

Derrière Access, ni un script ni votre CI ne voient `<app>.alson-dev.fr` (ils reçoivent une redirection 302 vers
la page de connexion). Pour savoir si l'app répond, interrogez-la depuis son propre conteneur ; `exec` n'exige pas de
shell, seulement un client HTTP présent dans l'image :

```bash
kubectl exec -n monprojet-hello deploy/hello -- wget -qO- http://localhost:8000/health
# image Python sans wget ni curl :
kubectl exec -n monprojet-hello deploy/hello -- python -c \
  "import urllib.request; print(urllib.request.urlopen('http://localhost:8000/health').status)"
```

Cela prouve l'app, pas le trajet Cloudflare → Traefik : celui-là se vérifie dans un navigateur.

Un refus (`Forbidden`) cite votre identité, `oidc:<login GitHub>` : si ce n'est pas la bonne, déconnectez kubelogin
(`kubectl oidc-login clean`) et recommencez.

## Secrets

Jamais de `Secret` en clair dans le dépôt : chiffrez-le avec le certificat du cluster visé
(`.github/homelab/sealing-dev.pem`, `.github/homelab/sealing-prod.pem`, dans votre dépôt et tenus à jour avec la
chaîne de livraison ; installez `kubeseal`). Un SealedSecret ne se déchiffre que dans **son**
cluster, **son** namespace et sous **son** nom.

```bash
kubectl create secret generic hello-cle -n monprojet-hello \
  --from-literal=API_KEY='…' --dry-run=client -o yaml \
  | kubeseal --cert .github/homelab/sealing-dev.pem --scope strict --format yaml > deploy/hello/dev/hello-cle.sealed.yaml
```

Ajoutez le fichier aux `resources` de `deploy/hello/dev/kustomization.yaml`, et refaites-le avec `.github/homelab/sealing-prod.pem`
pour `prod/` (valeur de prod, autre fichier). Le Secret apparaît sous le même nom, `hello-cle`, lisible par vos pods
(`envFrom`, `secretKeyRef` ou volume). Commande lancée hors de toute connexion au cluster : `kubeseal --cert` n'en
a pas besoin.

Passer le secret à l'app, dans le Deployment (dans `base/` si le Secret existe en dev et en prod, sinon par un patch
du seul environnement qui l'a) :

```yaml
env:
  - name: API_KEY
    valueFrom:
      secretKeyRef:
        name: hello-cle
        key: API_KEY
```

Ou toutes les clés d'un coup : `envFrom: [{secretRef: {name: hello-cle}}]`. Un Deployment qui cite un Secret absent
de son environnement ne démarre pas (`CreateContainerConfigError`). Pour changer une valeur : rechiffrer, remplacer
le fichier, puis, après la fusion, relancer le Deployment (« Restart » dans Argo CD) : une variable d'environnement
n'est relue qu'au redémarrage du pod.

## Arrivée et départ d'un membre

Écrivez à l'admin : login GitHub. L'ajout prend effet après sa PR et sa synchronisation (Authentik). Pour un
départ, prévenez aussi : il retire le compte, ferme ses sessions Access et Authentik, et la personne perd l'accès
dans l'heure (son jeton `kubectl` de dev, 10 minutes au plus). Pensez à retirer de votre côté ses droits sur vos
dépôts (code et déploiement).
