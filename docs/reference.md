# Référence (guide du kit, niveau 3)

Ce que le homelab impose, ce qu'il fournit, ce qu'il ne garantit pas, et quoi faire d'un refus. Le parcours de
départ est le tutoriel du [modèle](https://github.com/aslon/homelab-tenant-template) ; le quotidien, l'[usage
courant](usage.md).

## Les règles

Chacune est vérifiée à l'entrée du cluster, et rejouée par la CI à chaque PR ; une ressource qui ne la respecte pas
est refusée avec le message cité.

| Règle | Message en cas de refus |
|---|---|
| `runtimeClassName: gvisor` sur chaque pod | `runtimeClassName doit valoir gvisor (ADR-021).` |
| Pas de root, pas d'élévation, `drop: [ALL]`, seccomp `RuntimeDefault` (Pod Security « restricted ») | `violates PodSecurity "restricted:latest"` |
| Limites `cpu`, `memory` et `ephemeral-storage` sur chaque conteneur | `Chaque conteneur doit déclarer resources.limits…` |
| `sizeLimit` sur chaque `emptyDir` | `Chaque emptyDir doit déclarer sizeLimit.` |
| `terminationGracePeriodSeconds` ≤ 30 | `terminationGracePeriodSeconds ne peut pas dépasser 30 secondes.` |
| Labels `app` et `team` sur Deployment, StatefulSet, CronJob, Job | `Le label app est obligatoire…`, `Le label team … doit valoir monprojet.` |
| Image avec digest (`nom:tag@sha256:…`, tag facultatif), jamais `:latest`, registres `docker.io`, `ghcr.io`, `quay.io`, `registry.k8s.io`, `rg.fr-par.scw.cloud` | `Le tag latest est interdit et un digest est obligatoire…`, `Registre non autorisé…` |
| Ingress : classe `traefik`, votre hôte et lui seul, pas d'annotation Traefik, pas de `defaultBackend` | `Hôte absent de l'annotation homelab.alson-lab.fr/allowed-hosts…`, `Annotation Traefik interdite…` |
| App protégée par Access (`access: true`, sur demande) : chaque Ingress porte `traefik.ingress.kubernetes.io/router.entrypoints: web`, seule annotation Traefik admise ; sans elle, l'app serait joignable hors d'Access | `App access: true : chaque Ingress porte l'annotation traefik.ingress.kubernetes.io/router.entrypoints: web…` |
| Service : ni `externalIPs`, ni `ExternalName`, ni NodePort, ni LoadBalancer | `spec.externalIPs est interdit.` ; quota dépassé pour les deux derniers |
| Volume : `storageClassName: tenant-local`, écrit explicitement ; 1 à 10 Gi | `StorageClass non autorisée : écrire storageClassName: tenant-local…` |
| Secret : uniquement en SealedSecret, portée strict | `Un SealedSecret d'équipe reste en portée strict…` |

Les règles exactes, telles que le cluster les applique, sont dans [`regles/admission.yaml`](../regles/admission.yaml).

**Types de ressources acceptés** : ConfigMap, PersistentVolumeClaim, Service, ServiceAccount, Deployment,
StatefulSet, HorizontalPodAutoscaler, CronJob, Job, SealedSecret, Ingress, PodDisruptionBudget. Tout le reste (Secret
en clair, Role, NetworkPolicy, Namespace…) est refusé par Argo CD : c'est l'admin qui pose ce socle.

**Quota par namespace** (à demander à l'admin s'il ne suffit pas) : 2 CPU et 2 Gi demandés, 4 CPU et 4 Gi en limite,
20 pods, 10 Services, 5 Ingress, 5 volumes pour 20 Gi, 10 SealedSecret.

**Réseau** : sortie vers Internet en TCP 80 et 443 seulement (autres ports sur demande), DNS ouvert ; aucun accès
aux réseaux privés ni aux autres namespaces ; entrée uniquement par votre nom d'hôte.

**API Kubernetes** : le ServiceAccount `default` de votre namespace ne monte pas de jeton (posé par l'admin), un pod
qui ne déclare rien n'en reçoit donc pas. Un ServiceAccount à vous, ou `automountServiceAccountToken: true`, en
monte un, mais sans aucun droit (vous ne pouvez créer ni Role ni RoleBinding). N'en demandez un que si l'app
appelle vraiment l'API ; sinon, écrivez `automountServiceAccountToken: false` dans vos pods, par clarté.

## Le dépôt de déploiement

- Argo CD lit `deploy/<app>/dev/` et `deploy/<app>/prod/` sur `main`, et rien d'autre.
- Kustomize est le format éprouvé (celui du modèle) ; un dossier de YAML bruts marche aussi. Rendu sans helm, sans
  exec ni plugins.
- Namespace : `<projet>-<app>`, le même dans les deux clusters. Noms d'hôtes : `<app>.alson-dev.fr` en dev,
  `<app>.alson-lab.fr` en prod, attribués par l'admin.

## Remis par l'admin

Projet ouvert par le guichet : rien n'est remis. `./init.sh` crée les clés de déploiement et les pose lui-même ;
vos adresses se déduisent du nom du projet. Projet hors guichet (demande envoyée à l'admin) :

- Le nom de votre projet (celui de son app) et ses noms d'hôtes.
- Un fichier `cles-<projet>.pub` : deux **clés de déploiement** (une par cluster), à poser **en lecture seule** sur
  votre dépôt de déploiement. `./init.sh <projet> --gh --cles <fichier>` les affiche avec l'adresse où les coller, puis
  vérifie qu'elles sont posées en lecture seule. À la main : Settings → Deploy keys → Add deploy key, sans cocher
  « Allow write access ».
- `homelab-dev-<projet>.yaml`, pour `kubectl` en lecture sur dev (sans secret ; à utiliser si vous le souhaitez).

Les deux certificats publics de scellement ne sont plus remis : ils sont dans le dépôt, `.github/homelab/sealing-dev.pem`
et `.github/homelab/sealing-prod.pem`, et dans le kit (`certs/`). Un changement de certificat arrive avec la chaîne de
livraison (avertissement « Chaîne de livraison à mettre à jour »).

## Dépannage

| Symptôme | Cause | Correction |
|---|---|---|
| Access : « That account does not have access » | Bouton « Google » au lieu d'« Authentik », compte GitHub différent de celui déclaré, ou déclaration pas encore appliquée par l'admin | Se reconnecter par « Authentik » avec le compte GitHub déclaré ; sinon, demander à l'admin |
| Authentik : « Identité … non autorisée sur ce homelab » | Compte GitHub non déclaré, ou retiré | Demander à l'admin |
| Argo CD : « Identité … non autorisée sur ce homelab » | Compte GitHub différent de celui déclaré | Se connecter à GitHub avec le compte déclaré ; sinon, demander à l'admin |
| Argo CD : aucune Application visible | Groupe du projet pas encore appliqué, ou première livraison pas encore faite | Attendre quelques minutes, puis demander à l'admin |
| `ComparisonError` avec une erreur d'authentification ou de dépôt introuvable | Clé de déploiement absente du dépôt, ou adresse du dépôt différente de celle déclarée | Poser les deux clés, lecture seule ; vérifier l'adresse SSH avec l'admin |
| `ComparisonError … app path does not exist` | Dossier `deploy/<app>/<env>/` absent sur `main` | Le créer et pousser |
| CI `REFUS … : <message>`, ou ressource refusée dans Argo CD | Règle du homelab | Corriger le YAML d'après la [table des règles](#les-règles), pousser |
| `is not permitted in project` | Type de ressource non accepté | Le retirer (voir la liste des types) |
| `exceeded quota` | Quota du namespace | Réduire, ou demander plus à l'admin |
| Pod en `CrashLoopBackOff` | L'app elle-même (port < 1024, écriture dans un dossier en lecture seule, root, appel système refusé par gVisor) | Image « unprivileged », port > 1024 |
| Pod redémarré avec `OOMKilled` pendant une grosse écriture (import, envoi de fichiers, archive), alors que l'app consomme peu | Sous gVisor, le cache d'écriture compte dans la mémoire du pod : il dépasse la limite avant d'être écrit sur le disque | Relever `limits.memory` (quelques centaines de Mi pour une base ou un import) ; écrire par morceaux en forçant l'écriture sur disque (`fsync`) |
| Écriture refusée : `No space left on device` | Volume plein : sa taille demandée est une limite dure | Faire de la place, ou un volume plus grand (un volume ne s'agrandit pas : copier les données dans un nouveau) |
| 404 sur l'hôte (`404 page not found`) | Hôte de l'Ingress différent de celui attribué, app pas encore déployée, ou, en prod, exposition pas encore faite par l'admin | Vérifier `host:` et l'état de l'Application dans Argo CD ; en prod, demander à l'admin |
| 403 CSRF à la connexion à un formulaire (admin Django, etc.) | L'app voit du HTTP alors que le navigateur est en HTTPS (TLS terminé par Cloudflare) | Déclarer l'origine `https://<hôte>` de confiance ([app avec état](usage.md#exemple--une-app-avec-une-base-sqlite)) |
| `kubectl` : `bind: address already in use` | Port local du tunnel déjà pris | Un autre port, dans `cloudflared` et dans `server:` |
| livrer : `Not Found` à l'étape « Jeton de la GitHub App » | Repli GitHub App : variable `HOMELAB_APP_CLIENT_ID` posée, App non installée sur le dépôt | **Install App** → ce dépôt ([livrer avec une GitHub App](usage.md#livrer-avec-une-github-app)) ; ou supprimer la variable pour revenir à l'approbation |
| livrer, publier, promouvoir : « GitHub Actions is not permitted to create or approve pull requests » | Réglage du dépôt absent | **Settings → Actions → General → Workflow permissions → Allow GitHub Actions to create and approve pull requests**, puis **Re-run** |
| « Aucun run à approuver » (job approbation) | Aucun run `homelab.yml` en attente pour la PR en 3 min : réglage du dépôt absent, workflow `homelab` désactivé, ou GitHub a changé l'approbation | Vérifier le réglage ci-dessus et l'onglet Actions, puis **Re-run** ; sinon passer à une [GitHub App](usage.md#livrer-avec-une-github-app) |
| « Approbation refusée » (job approbation) | Le run ou la PR ne correspondent pas à ce que le workflow a ouvert (commit ajouté sur la branche, autre workflow, autre auteur, deux runs en attente) : rien n'est approuvé | Ne poussez rien sur une branche `livraison/…` ; relancez **livrer** (la livraison suivante remplace la PR) |
| « Approbation refusée par GitHub » | GitHub n'accepte plus l'approbation par le workflow (`HTTP 403`) | Passer à une [GitHub App](usage.md#livrer-avec-une-github-app), puis **Re-run** |
| livrer : « Aucun check sur la PR » | CI du homelab pas lancée sur la PR « dev: » en 3 min : workflow `homelab` désactivé, run non approuvé, ou Actions saturé | Activer le workflow `homelab` (onglet Actions), puis **Re-run** de livrer |
| livrer : « Check en échec » | Un check rouge sur la PR « dev: » (le homelab refuse `deploy/`) ; la PR reste ouverte, rien n'est déployé | Lire le check, corriger `deploy/` ou `app/` : la livraison suivante remplace la PR |
| livrer : « Fusion impossible » | Approbation obligatoire ou « Require branches to be up to date » dans le ruleset de `main`, squash désactivé (**livrer** fusionne la PR « dev: » en squash), conflit, ou commit ajouté sur la branche depuis la vérification | Retirer ces règles ([usage](usage.md#protéger-main)), cocher **Settings → General → Allow squash merging** ; sinon résoudre le conflit |
| livrer : « Version non proposée » | `/health` de dev demande une connexion Access : dev non vérifiable. Anormal, ce chemin est ouvert en dev | Prévenir l'admin ; en attendant, vérifier dev, puis **Actions → promouvoir** |
| « Test de fumée sauté » | `/health` derrière Access : app de prod `access: true` (en dev, anormal) | Rien à faire en prod `access: true` (vérifiez à la main) ; en dev, prévenir l'admin |
| « Test de fumée en échec … dernière réponse » | La version livrée ne répond pas `ok <tag>` sur `/health` en 6 min (pod en échec, ancienne version, route absente) | Argo CD : état et journaux du pod ; `HOMELAB_FUMEE` = `off` tant que l'app n'a pas de `/health` |
| Demande du guichet fermée avec « ce compte n'est pas qualifié » | Votre compte GitHub n'est pas encore admis sur le homelab, ou `gh` est connecté sur un autre compte | Envoyer votre compte GitHub à l'admin et attendre sa réponse ; supprimer les clés `argocd-dev` et `argocd-prod` (**Settings → Deploy keys**), puis relancer `./init.sh` |
| `demarrer.sh` : « lit vos réponses au clavier » | Script lancé par `curl … \| bash` : il ne peut pas lire vos réponses | Le lancer par `bash <(curl -fsSL …)`, ou en deux lignes (README du modèle) |
| `init.sh --gh` : « … n'en est pas admin » | `gh` connecté sur un autre compte que le propriétaire du dépôt | `gh auth status`, `gh auth switch` (ou `gh auth login`), puis relancer |
| `init.sh --gh` : « gh auth refresh -s workflow » ou « gh auth setup-git » | `origin` en https : `gh` sans le droit de pousser `.github/workflows/`, ou git ne passe pas par `gh` | La commande affichée, puis relancer |
| `init.sh --gh` : « clé … prévue pour le dépôt …, origin est … » | Fichier de clés fait pour un autre nom de dépôt que celui créé | Prévenir l'admin avec le nom exact du dépôt (`<vous>/<projet>-deploy`) : il refait le fichier |
| `init.sh --gh` : « posée en écriture » | Clé collée avec « Allow write access » coché | La supprimer dans **Settings → Deploy keys**, la recoller sans cocher, relancer |
| `init.sh --gh` : « AVERTISSEMENT : aucune protection de main sans GitHub Pro » | Dépôt privé sur un compte gratuit : GitHub refuse le ruleset | Passer à GitHub Pro puis relancer, ou rendre le dépôt public ; sinon, recopier l'avertissement à l'admin |
| `--registre` : « jeton refusé : un jeton classique commence par ghp_ » | Jeton *fine-grained* (`github_pat_…`) : il ne lit pas ghcr.io | Jeton classique `read:packages` du compte machine ([image privée](usage.md#image-publique-ou-privée)) |
| `--registre` : « date refusée » | Date pas au format `AAAA-MM-JJ`, ou déjà passée | La date affichée par GitHub à la création du jeton ; un jeton expiré est à refaire |
| `--registre` : « kubeseal introuvable » | Outil absent du poste | `brew install kubeseal`, ou un binaire des [releases](https://github.com/bitnami-labs/sealed-secrets/releases) |
| `--registre` : « sealing-dev.pem absent » | Chaîne de livraison d'avant le kit v1.12.0 | La mettre à jour (avertissement « Chaîne de livraison à mettre à jour » du check `homelab`) |
| livrer : « Image privée sans jeton » (build en échec, aucune PR dev) | Image privée sur ghcr.io, sans `imagePullSecrets` dans `deploy/<app>/` | Image publique, ou jeton scellé ([image publique ou privée](usage.md#image-publique-ou-privée)), puis **Re-run all jobs** |
| `ImagePullBackOff` après « Visibilité de l'image inconnue » | ghcr.io n'a pas répondu à la vérification : image privée sans jeton passée quand même | Même correctif que ci-dessus |
| « Chaîne de livraison à mettre à jour » (avertissement du check `homelab`) | Des fichiers de `.github/` sont une ancienne version de ceux du modèle | Sur une branche, lancer la commande de l'avertissement, relire `git diff`, ouvrir une PR ([usage](usage.md#mettre-à-jour-la-ci-pr-dependabot)) |
| « version-kit inutile » (avertissement du check `homelab`) | `homelab.yml` d'avant le kit v1.11.0 : la version du kit est maintenant lue dans `uses:` | Retirer la ligne `version-kit` de `.github/workflows/homelab.yml` |
| publier : « Prod sans cette version » | « fumée prod » relancée (Re-run) avant la fusion de la PR prod du run, ou prod changée depuis | Fusionner la PR prod du run : la fumée se relance seule |
| publier : « Version vX.Y.Z refusée » (release redevenue brouillon) | Numéro hors `vX.Y.Z`, commit sans image, pas la version qui tourne en dev, ou pas de statut « dev » vert (fumée de dev en échec ou sautée) | Publier le brouillon tenu par **livrer** (sa cible est le commit vérifié en dev), après une livraison verte |
| publier : « Vérification de vX.Y.Z impossible » | GitHub ou le registre n'ont pas répondu ; rien n'est défait, la release reste publiée sans PR prod | **Re-run all jobs** sur le run publier |
| livrer ou promouvoir : « … se lance depuis main » | Workflow lancé à la main depuis une autre branche | Fusionner la PR, puis **Run workflow** sur `main` |
| livrer : « Commit plus ancien que dev » | Vieux run relancé : dev a déjà une version plus récente | Rien à faire ; pour revenir en arrière, `git revert` sur `main` |
| livrer : « Statut dev non écrit » | Dev est vérifiée, mais GitHub n'a pas enregistré la preuve | **Re-run failed jobs** |
| « PR remplacées non fermées » (avertissement) | API GitHub indisponible pendant la livraison | Fermer à la main les anciennes PR de livraison |
| « Statut prod non écrit », « Notes de vX.Y.Z non mises à jour », « PR prod non commentée », « Étiquette livraison non posée », « Nom vX.Y.Z non ajouté à l'image » (avertissements) | API GitHub ou registre en erreur passagère ; sans effet sur le déploiement | Rien d'obligatoire : **Deployments → prod** fait foi ; la PR non étiquetée apparaîtra dans les notes de version |
| `kubectl` : `Forbidden` | Action hors de vos droits (lecture et `exec` seulement), ou mauvaise identité | Voir l'[usage](usage.md#kubectl-sur-dev) ; `kubectl oidc-login clean` |

## Ce que le homelab ne garantit pas

À lire avant d'y mettre quoi que ce soit d'important.

- **Données** : les volumes ne sont **pas sauvegardés**. Sauvegardez vous-même ce qui compte (export vers votre
  propre stockage). Pas de base de données fournie par la plateforme.
- **Disponibilité** : un seul serveur, une seule fibre domestique, aucun engagement de service. Coupures possibles
  (maintenance, panne, mise à jour), sans préavis garanti.
- **Journaux** : seuls ceux des pods en cours d'exécution se lisent, dans Argo CD ou par `kubectl` en dev ; rien
  n'est conservé.
- **Notifications** : aucune de la plateforme. Avec le modèle, un run rouge de **livrer** ou **fumee** (courriel
  d'échec de GitHub, onglet Actions, Deployments) signale l'échec ; Argo CD en montre la cause.
- **Délai** : Argo CD relit votre dépôt de déploiement toutes les 3 minutes environ (pas de webhook).
- **Retour arrière** : par `git revert` sur `main`, ou **Actions → promouvoir** avec une version publiée. Le retour arrière de l'interface d'Argo CD est refusé, la
  synchronisation étant automatique : `main` reste la seule vérité. Un revert remet les manifests et l'image, pas
  les données : une migration de schéma déjà jouée, un volume déjà modifié restent en l'état ; prévoyez des
  migrations compatibles avec la version précédente.
- **Votre code** : personne ne le relit avant la production. Protégez `main` (PR et check obligatoires, pas de
  force-push), relisez la PR « prod: » avant de la fusionner, et retirez les droits d'un membre qui part.
- **App publique** : en prod, votre hôte est ouvert à tout Internet, sauf si vous avez demandé Access. Votre app
  porte sa propre authentification.
- **gVisor** : certaines apps n'y fonctionnent pas, et les écritures disque sont plus lentes.
- **Sortie Internet** : elle part avec l'adresse IP du domicile de l'admin. Un usage abusif (scan, envoi massif,
  relais) entraîne l'arrêt immédiat de vos apps.

## Ce que vous ne pouvez pas faire

Créer un namespace, toucher aux autres projets, ouvrir un port public autre que votre hôte HTTPS, joindre le réseau
de la maison, lancer un conteneur privilégié ou root, écrire dans le cluster autrement que par `main`. C'est voulu :
votre code arrive en production sans relecture de l'admin, ces règles sont la garantie qui le permet.
