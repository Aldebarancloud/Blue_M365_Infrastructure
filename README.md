# Blue M365 Infrastructure — démo Exchange vers Microsoft 365

Ce laboratoire déploie trois VM Windows Server 2022 dans Azure, installe Active Directory, Exchange Server Subscription Edition (SE) et Microsoft Entra Connect Sync, puis fait une **démo du Hybrid Configuration Wizard (HCW)** avec coexistence SMTP et migration des boîtes. Les authentifications des assistants Microsoft restent interactives. Aucun mot de passe ni média Exchange n'est versionné.

> **Scénario demandé** : **Classic Full Hybrid via HCW**. Le DNS public MX/Autodiscover reste dirigé vers Exchange pendant la migration, les boîtes locales et cloud coexistent, puis les enregistrements publics basculent vers Microsoft 365 après vérification. Le **DNS AD interne demeure sur DC01** : changer le MX ne remplace pas Active Directory ni Entra Connect. La publication Exchange et la bascule DNS sont des étapes distinctes et explicites. Classic conserve Extended Protection sur EWS quand Exchange publie HTTPS directement.

## Architecture

| Ressource | Rôle | Valeur |
| --- | --- | --- |
| DC01 | AD DS, DNS, `DemoUsers` et OU par métier | `10.42.0.10`, `Standard_D2s_v5` |
| SYNC01 | Entra Connect et lancement du HCW | `10.42.0.20`, `Standard_D2s_v5` |
| EXCH01 | Exchange SE, disque de données Premium | `10.42.0.30`, `Standard_E16ds_v5` (128 Gio RAM) |
| VNet | `10.42.0.0/16` ; serveur `10.42.0.0/24` | DNS Azure au départ, puis DC01 après promotion |
| Azure Bastion Basic | Accès RDP par portail Azure | IP publique Bastion |
| NAT Gateway | Sortie HTTPS/SMTP si autorisée par Azure | IP publique **sortante** |
| IP publique Exchange (après préparation) | HTTPS 443 et SMTP 25 entrants | créée par `Enable-Exchange-Ingress.ps1` |

Les VM sont privées au départ ; EXCH01 reçoit une IP entrante **seulement après installation, mises à jour et certificat**. L'IP sortante du NAT est **différente** de l'IP entrante Exchange. Les disques système sont `Premium_LRS` ; base et journaux Exchange sont sur le disque Premium de 256 Gio en `E:`. Le temporaire Azure `D:` n'héberge aucune donnée Exchange. La file de transport et le pagefile sont sur le disque système Premium. La recommandation mémoire Mailbox est 128 Gio : vérifier quota et **coûts** (trois VM, Bastion, NAT, IP et disques). Arrêter les VM n'arrête pas la facturation des ressources réseau et des disques.

## Préparation

1. Sur un **poste Windows**, installer PowerShell 7, Azure CLI et Terraform (>= 1.7), et lancer `az login`. Disposer des droits de création Azure et du quota VM en `francecentral`.
2. Prévoir un tenant Microsoft 365 **commercial**, un domaine SMTP public contrôlé et **vérifié dans le tenant**, un fournisseur DNS où modifier les enregistrements, un certificat public tiers dont les SAN couvrent `mail.<domaine>` et `autodiscover.<domaine>`, des droits Global Administrator pour le premier HCW, un compte Exchange Organization Management, et les licences Microsoft applicables. Utiliser un tenant/une forêt de **démo dédiés** sans comptes de démonstration déjà synchronisés.
3. Se procurer l'ISO Exchange SE et les derniers SU/HU Microsoft ; installer les redistribuables Visual C++ 2012 et 2013 x64 sur EXCH01. Le [tableau officiel des builds](https://learn.microsoft.com/en-us/exchange/new-features/build-numbers-and-release-dates) indique `15.2.2562.57` pour Nov26SU au 29 novembre 2026. Conserver l'installateur Entra Connect Sync téléchargé, puis le copier sur **SYNC01 après la création de cette VM** et vérifier sa provenance et sa version.
4. Lancer `New-LabConfig.ps1` pour **choisir le domaine** avant le premier déploiement : `adDomain` est le nom de forêt créé sur DC01, `mailDomain` est le domaine SMTP public vérifié dans le tenant, et `publicDns.authoritativeZone` est la zone publique parente. L'assistant demande aussi l'ID d'abonnement et génère `mailHost` et `autodiscoverHost`. L'exemple propose `ad.demo.les2minutesducloud.com` et `demo.les2minutesducloud.com`, mais aucun de ces deux noms n'est codé en dur dans les scripts. Adapter le certificat et `netbiosName` au choix ; reporter le **MX exact fourni par Microsoft 365** dans `publicDns.m365MxTarget`. Le nom de forêt AD ne peut pas être changé simplement après sa promotion : choisir `adDomain` **avant** de lancer `01`. `azure.prefix` accepte 2 à 12 caractères minuscules/chiffres. Le JSON n'inclut aucun secret et est ignoré par Git. Les IP des VM doivent être entre `10.42.0.4` et `.254` et distinctes.

5. L'assistant crée deux fichiers éditables **`config/demo-ous.csv`** et **`config/demo-users.csv`** à partir des exemples versionnés. Le premier contient `Name,Description`, le second `Alias,OuName,GivenName,Surname`. L'exemple crée `OU=DemoUsers` puis trois OU métier :

   | OU métier | Utilisateur de test |
   | --- | --- |
   | IT | `alice` |
   | Finance | `bob` |
   | Commercial | `charlie` |

   Tu peux ajouter des lignes OU et utilisateurs, avec plusieurs utilisateurs dans une même OU. Au moins deux OU sont requises, chaque alias doit être unique et `OuName` doit correspondre à une OU déclarée. Les scripts lisent ces CSV pour créer les comptes AD, activer leurs boîtes, vérifier la synchronisation et bloquer la bascule DNS si l'un d'eux n'est pas migré. **Ne mets jamais de mot de passe dans les CSV.** Les fichiers de travail sont ignorés par Git ; les exemples restent dans la PR.
6. **Vérifier le type d'abonnement Azure** : le SMTP sortant TCP 25 est bloqué sur la plupart des abonnements hors Enterprise Agreement/MCA-E et certains Dev/Test exemptés. Si `Test-NetConnection <MX Microsoft 365> -Port 25` échoue depuis EXCH01, le scénario **Full** ne fonctionnera pas tel quel. Obtenir une exemption éligible ou concevoir un relais SMTP compatible avec le transport hybride avant d'activer la publication ; voir [restrictions SMTP Azure](https://learn.microsoft.com/en-us/troubleshoot/azure/virtual-network/troubleshoot-outbound-smtp-connectivity).

### Domaine OVHcloud pour ce lab

Le sous-domaine choisi est `demo.les2minutesducloud.com`. Dans la zone publique `les2minutesducloud.com` hébergée chez OVHcloud, les noms à renseigner sont `demo` (MX, TXT de vérification et SPF), `mail.demo` (A) et `autodiscover.demo` (A puis CNAME). Laisser les MX et Autodiscover du domaine principal inchangés. `adDomain=ad.demo.les2minutesducloud.com` est une zone **interne** hébergée par DC01 : ne pas la déléguer publiquement. Vérifier que les serveurs DNS **autoritaires** du domaine utilisent OVHcloud ; si la zone publique est déléguée ailleurs, éditer cet autre fournisseur. Voir [éditer une zone DNS OVHcloud](https://docs.ovhcloud.com/fr/guides/web-cloud/domains/dns-zone-edit).

Si l'on souhaite héberger aussi la **zone publique** soi-même, il faut des serveurs DNS autoritaires publics et une délégation depuis le registrar ; cette option n'est pas créée par le lab. Le contrôleur de domaine DC01 ne doit servir que la zone DNS AD interne. La cible MX propre au tenant reste à reporter dans `lab.json` avant déploiement.

## 0. Déployer Azure

Depuis PowerShell 7 sur le poste Windows :

```powershell
pwsh -File .\scripts\New-LabConfig.ps1
# Adapter config/demo-ous.csv, config/demo-users.csv et config/lab.json (MX, région...), puis :
az login
pwsh -File .\scripts\Deploy-Lab.ps1
```

Le script initialise **Terraform** avec un state local sous `%LOCALAPPDATA%\BlueM365Infrastructure\<subscriptionId>\<prefix>\terraform.tfstate`, dans un dossier limité au compte Windows, à SYSTEM et aux administrateurs. **Ce state et ses sauvegardes contiennent les mots de passe administrateur VM** : conserver le poste chiffré, ne jamais envoyer ces fichiers sur GitHub, ne pas supprimer/perdre le state avant de détruire le lab. Au premier déploiement, le script **génère trois mots de passe distincts** compatibles avec Azure, les affiche une fois et les conserve chiffrés par DPAPI pour les exécutions suivantes avec le même compte Windows. Le fichier de variables temporaire est supprimé après chaque exécution. Examiner et confirmer le plan Terraform interactif. Pour retrouver les mots de passe VM depuis une console privée sur **le même poste et le même compte** : `pwsh -File .\scripts\Get-LabVmPasswords.ps1 -Reveal`. Éviter la transcription de console pendant leur affichage. Les opérations Azure sont **facturables**. Le DNS Azure initial permet de récupérer le code sur **DC01 avant sa promotion**, puis sur les autres VM, via Bastion. Télécharger l'archive de la branche publique :

```powershell
$url = 'https://github.com/Aldebarancloud/Blue_M365_Infrastructure/archive/refs/heads/feature/exchange-se-hcw-demo.zip'
Invoke-WebRequest $url -OutFile C:\lab.zip
Expand-Archive C:\lab.zip -DestinationPath C:\Lab -Force
Set-Location (Get-ChildItem C:\Lab -Directory | Select-Object -First 1 -ExpandProperty FullName)
# Copier depuis le poste Windows les trois fichiers config/lab.json,
# config/demo-ous.csv et config/demo-users.csv à ces chemins sur chaque VM.
```

Les scripts invités se lancent dans **Windows PowerShell 5.1 élevé** sur la VM désignée ; les scripts Azure tournent dans PowerShell 7 sur le poste. Copier les CSV de travail avec `lab.json` via un transfert privé : les fichiers d'exemple de l'archive ne remplacent pas tes choix. Après fusion de la PR, utiliser la branche `main` dans l'URL de l'archive ; garder la même version de code sur les trois VM.

## 1. AD et jointure

Au premier déploiement, Terraform crée la VM **DC01** et le VNet utilise le DNS Azure : on peut donc télécharger le code sur DC01 **avant** la création d'AD. Sur **DC01**, lancer `01-Initialize-Domain.ps1` en administrateur local. Il **génère le mot de passe DSRM**, l'affiche avant de redémarrer la VM : le placer immédiatement dans un coffre sécurisé. **Relancer le script** après reconnexion : il crée le domaine `adDomain`, DNS, le suffixe UPN, l'OU racine `DemoUsers`, les OU métier du premier CSV et **tous les comptes du second CSV**. Chaque nouveau compte reçoit un mot de passe fort généré et affiché une fois ; conserver ces valeurs dans un coffre sécurisé, sans transcription de console. Un compte existant inattendu bloque la procédure. Vérifier sur DC01 :

```powershell
Get-ADUser -SearchBase "OU=DemoUsers,$((Get-ADDomain).DistinguishedName)" -Filter * -Properties UserPrincipalName,Enabled |
  Select-Object SamAccountName,UserPrincipalName,Enabled
```

Pour ajouter un métier ou des utilisateurs après coup, modifier les CSV sur le poste, recopier les fichiers à **DC01**, relancer `01`, puis les recopier à **EXCH01** et relancer `05` pour activer les nouvelles boîtes. Vérifier/étendre explicitement le filtre d'OU Entra Connect et synchroniser ; les scripts n'effacent pas automatiquement les comptes retirés des CSV. Pour changer un mot de passe AD sur DC01, un nouveau mot de passe est généré et affiché :

```powershell
.\scripts\Set-LabDemoUserPassword.ps1 -Alias alice
# Ou pour générer un nouveau mot de passe pour chaque compte :
.\scripts\Set-LabDemoUserPassword.ps1 -All
# Pour choisir exceptionnellement un mot de passe toi-même :
.\scripts\Set-LabDemoUserPassword.ps1 -Alias alice -Prompt
```

Une commande autonome permet aussi de générer un mot de passe compatible sans modifier AD : `pwsh -File .\scripts\New-LabPassword.ps1 -Length 24`. Les nouveaux mots de passe restent hors des CSV et de Git. Si la synchronisation des mots de passe Entra est active, déclencher/attendre un cycle de synchronisation après la modification.

Revenir au **poste Windows** :

```powershell
pwsh -File .\scripts\Switch-Lab-Dns.ps1
```

Le script met `azure.domainDnsReady` à `true` dans le `lab.json` local et relance `Deploy-Lab.ps1` pour appliquer le DNS de DC01 avec **le même state Terraform** et les mots de passe VM récupérés par DPAPI. En cas d'annulation du plan ou d'échec, inspecter/réexécuter Terraform avant de poursuivre. Redémarrer **SYNC01** et **EXCH01** pour renouveler leur configuration DNS. Ensuite, lancer séparément `02-Join-Domain.ps1` sur ces deux VM, fournir un compte AD autorisé et attendre les redémarrages. Les VM utilisent DHCP ; les IP privées statiques sont sur les NIC Azure. Le basculement DNS **doit précéder** les jointures au domaine.

## 2. Installer Exchange SE et créer les boîtes

Sur **EXCH01**, mettre à jour Windows, installer les deux redistribuables Visual C++ x64 officiels, monter l'ISO Exchange sur une lettre **autre que D: et E:** (par exemple G:). Le script installe le rôle IIS et s'arrête si le module **[IIS URL Rewrite 2.1 x64](https://learn.microsoft.com/en-us/exchange/plan-and-deploy/deployment-ref/ms-exch-setupreadiness-iisurlrewritenotinstalled)** manque : installer alors le module depuis Microsoft et relancer. Avec un compte AD **Schema Admins + Enterprise Admins**, identifier le disque de données **neuf de 256 Gio (LUN 0)** avant de le formater :

```powershell
Get-Disk | Format-Table Number,FriendlyName,Size,PartitionStyle,Location
.\scripts\03-Install-Exchange.ps1 -MediaPath 'G:\' -InitializeDataDisk -DataDiskNumber <numero_du_disque_LUN_0>
# Après chaque redémarrage demandé, relancer sans -InitializeDataDisk :
.\scripts\03-Install-Exchange.ps1 -MediaPath 'G:\'
```

Le script refuse un disque non vierge ou de taille inattendue. Il place le pagefile sur le disque système Premium, installe UCMA depuis l'ISO, prépare AD via Setup et installe Exchange Mailbox. Appliquer ensuite les **derniers SU/HU officiels**, redémarrer, et dans l'**Exchange Management Shell** élevée :

```powershell
.\scripts\04-Configure-Exchange.ps1
.\scripts\05-Create-Demo-Mailboxes.ps1
```

`04` crée une **stratégie d'adresses active** pour `DemoUsers` et ses sous-OU, active MRSProxy et vérifie qu'**Extended Protection reste active sur EWS frontal** avant la publication HTTPS. HCW ajoutera à cette stratégie l'adresse secondaire de coexistence. Vérifier le niveau SU/HU et l'ensemble des réglages de protection avec [Exchange HealthChecker](https://learn.microsoft.com/en-us/exchange/plan-and-deploy/post-installation-tasks/security-best-practices/exchange-extended-protection) : `Get-ExchangeServer` ne les indique pas. Recontrôler EWS après toute mise à jour Exchange. `05` active les boîtes Exchange pour **tous les comptes AD des OU métier** déjà créés sur DC01 ; il s'arrête si un compte manque ou diverge. Si Setup échoue, consulter `C:\ExchangeSetupLogs`.

### 2 bis. Préparer DNS et publication Exchange

Dans l'EMS sur **EXCH01**, importer le certificat public PFX (transfert privé, jamais via Git), vérifier le SAN, affecter IIS/SMTP, définir les URL et **tester SMTP sortant 25** vers le MX de Microsoft 365 :

```powershell
.\scripts\Prepare-Full-Hybrid.ps1 -PfxPath 'C:\Certs\hybrid-demo.pfx'
```

Sur **DC01**, créer seulement deux zones DNS internes d'hôte, `mail.<domaine>` et `autodiscover.<domaine>`, pointant vers l'IP **privée** d'EXCH01, sans masquer l'ensemble de la zone publique :

```powershell
.\scripts\Prepare-Internal-Mail-Dns.ps1
```

Sur le **poste Windows**, une fois Exchange mis à jour et le certificat vérifié, publier EXCH01 en 25/443 et relever son IP publique **entrante** :

```powershell
pwsh -File .\scripts\Enable-Exchange-Ingress.ps1 -CertificateAndUpdatesVerified
```

Le script garde l'état dans `azure.exchangeIngressEnabled` et relance **Terraform** avec le même state et les trois mots de passe récupérés par DPAPI ; confirmer le plan, puis relever l'IP entrante dans son output. Il expose Exchange à Internet : maintenir le serveur corrigé et consulter ses journaux. L'**IP du NAT** est l'IP **sortante** ; relever les deux IP séparément dans Azure. Chez OVHcloud, préparer les enregistrements publics suivants avant HCW et conserver leurs valeurs pendant toute la migration :

| Type | Nom | Valeur initiale (Exchange local) | Valeur finale (Microsoft 365) |
| --- | --- | --- | --- |
| A | `mail.<mailDomain>` | IP publique **entrante** EXCH01 | retirer après arrêt du service local |
| A puis CNAME | `autodiscover.<mailDomain>` | IP publique EXCH01 ou CNAME vers `mail.<mailDomain>` | CNAME vers `autodiscover.outlook.com` |
| MX | `<mailDomain>` | `mail.<mailDomain>` | **valeur MX exacte** affichée dans Microsoft 365 Admin Center, `*.mail.protection.outlook.com` |
| TXT SPF | `<mailDomain>` | un seul SPF autorisant IP **NAT sortante** et `include:spf.protection.outlook.com` si ces deux chemins envoient | un seul SPF Microsoft 365 adapté aux expéditeurs restants |

Choisir un TTL court (exemple 300 s) en amont et conserver les enregistrements de **vérification du domaine**. Prévoir aussi DKIM/DMARC et vérifier les chemins d'envoi réels. Le MX doit viser un **nom DNS**, pas directement une adresse IP. Tester de l'extérieur TCP 25/443, le certificat, EWS/MRSProxy et la remise locale avant HCW Full.

Avant HCW, sur **EXCH01** dans EMS, exécuter le contrôle de fonctionnement. Il exige une base montée sur E:, tous les services requis, une boîte Exchange pour chaque ligne du CSV, le certificat public IIS/SMTP, EWS/MRSProxy avec Extended Protection, le DNS interne, un `Test-Mailflow` réussi et le SMTP sortant 25 vers Microsoft 365 :

```powershell
.\scripts\12-Test-Exchange-Readiness.ps1
```

Ce contrôle local ne remplace pas les essais **depuis Internet** sur les ports 25/443 ni un vrai message entrant/sortant. Corriger toute erreur avant de lancer HCW.

## 3. Entra Connect Sync sur SYNC01

Après création de **SYNC01**, y transférer l'installateur **Microsoft Entra Connect Sync** déjà téléchargé. Vérifier qu'il provient du Microsoft Entra admin center et utiliser son assistant interactif sur SYNC01. Choisir **Custom**, la forêt du lab, **Password Hash Synchronization**, la fonctionnalité facultative **Exchange hybrid deployment**, et filtrer la synchronisation sur `DemoUsers` **et ses sous-OU métier** seulement. Vérifier explicitement que chaque sous-OU est sélectionnée ; ne pas synchroniser toute la forêt par défaut. Configurer l'**authentification par application** dans l'assistant : l'authentification héritée prend fin le 7 avril 2027. Vérifier que **tous les comptes de `demo-users.csv`** sont **synchronisés** dans Entra et **MailUser** dans Exchange Online, sans boîte cloud créée prématurément. Puis :

```powershell
.\scripts\06-Check-Sync-And-HCW.ps1
```

## 4. Démo du Hybrid Configuration Wizard (Classic Full)

Sur **SYNC01**, avec un compte Exchange **Organization Management** et administrateur local, ouvrir [le téléchargement officiel HCW](https://aka.ms/hybridwizard) dans Edge et lancer la dernière version. Pour la première configuration du tenant, s'authentifier côté Microsoft 365 avec un **Global Administrator**. Vérifier HTTPS sortant vers Microsoft 365, HTTPS et WinRM de SYNC01 vers EXCH01, HTTPS public vers EXCH01 et SMTP entrant/sortant de l'organisation Exchange.

1. Choisir **EXCH01** comme Exchange local et le tenant commercial comme organisation cloud ; valider les connexions.
2. Choisir **Full Hybrid Configuration** et sélectionner `mailDomain`. Garder la configuration par défaut de l'application hybride dédiée/OAuth/free-busy ; ne pas sélectionner **Centralized Mail Transport** pour cette démo.
3. Choisir **Use Exchange Classic Hybrid Topology**. Sélectionner le certificat public installé sur EXCH01 pour le transport sécurisé et fournir l'hôte SMTP public `mail.<mailDomain>` lorsque demandé. EWS/MRSProxy doit être accessible en HTTPS depuis Exchange Online.
4. Terminer par **Update** ; conserver le rapport HCW. Contrôler `Get-MigrationEndpoint` dans Exchange Online (type `ExchangeRemoteMove`), MRSProxy côté Exchange, les connecteurs de transport, et les tests mail local/cloud et free/busy.

Sur EXCH01 dans EMS, appliquer la stratégie enrichie par HCW aux deux boîtes, vérifier les proxys de coexistence, puis sur SYNC01 déclencher/attendre une synchronisation Delta Entra avant de lancer un lot :

```powershell
.\scripts\Apply-HCW-Coexistence.ps1 -CoexistenceDomain 'votretenant.mail.onmicrosoft.com' # EXCH01 / EMS
.\scripts\06-Check-Sync-And-HCW.ps1                                    # SYNC01
```

Le **MX public reste sur Exchange** durant la coexistence. HCW configure les connecteurs hybrides, mais ne change **pas** le MX. Les messages de l'extérieur arrivent donc au serveur local, puis les destinataires cloud sont acheminés par les connecteurs configurés par HCW. La publication EWS/MRS et Autodiscover passe par HTTPS public avec Extended Protection sur EWS ; SMTP passe par TCP 25. Vérifier la [matrice HCW](https://learn.microsoft.com/en-us/exchange/hybrid-configuration-wizard-options).

## 5. Migrer Alice, Bob puis Charlie vers Exchange Online

Vérifier `Get-Recipient alice@<mailDomain>` = `MailUser` côté Exchange Online. HCW indique le domaine de coexistence `<tenant>.mail.onmicrosoft.com`. Sur SYNC01, avec Exchange Online PowerShell :

```powershell
Install-Module ExchangeOnlineManagement -Scope CurrentUser
.\scripts\07-Start-Demo-Migration.ps1 -AdminUpn 'admin@votretenant.onmicrosoft.com' -CoexistenceDomain 'votretenant.mail.onmicrosoft.com'
.\scripts\08-Check-Migration.ps1 -AdminUpn 'admin@votretenant.onmicrosoft.com' -UserEmail 'alice@demo.les2minutesducloud.com'
```

Le script reprend **l'endpoint créé par HCW** ; il ne crée pas un nouvel endpoint. Au statut `Synced`, finaliser dans **Exchange Admin Center > Migration**, ou avec `Complete-MigrationBatch -Identity BlueDemo-Alice` en session Exchange Online. Relancer `08` et attribuer la licence Exchange Online après migration dans le délai indiqué par Microsoft (au plus 30 jours). Pour une démo entièrement graphique, créer le lot **Remote move migration** dans EAC après HCW.

Pendant cette première migration, laisser **Bob et Charlie sur EXCH01** : vérifier les échanges entre Alice cloud et Bob local, le courrier entrant via le MX local et le free/busy. Ensuite migrer Bob, finaliser son lot et vérifier sa boîte :

```powershell
.\scripts\07-Start-Demo-Migration.ps1 -AdminUpn 'admin@votretenant.onmicrosoft.com' -CoexistenceDomain 'votretenant.mail.onmicrosoft.com' -UserAlias bob -BatchName BlueDemo-Bob
.\scripts\08-Check-Migration.ps1 -AdminUpn 'admin@votretenant.onmicrosoft.com' -BatchName BlueDemo-Bob -UserEmail 'bob@demo.les2minutesducloud.com'
```

Terminer avec Charlie et vérifier son lot avant de toucher aux DNS publics :

```powershell
.\scripts\07-Start-Demo-Migration.ps1 -AdminUpn 'admin@votretenant.onmicrosoft.com' -CoexistenceDomain 'votretenant.mail.onmicrosoft.com' -UserAlias charlie -BatchName BlueDemo-Charlie
.\scripts\08-Check-Migration.ps1 -AdminUpn 'admin@votretenant.onmicrosoft.com' -BatchName BlueDemo-Charlie -UserEmail 'charlie@demo.les2minutesducloud.com'
```

Si tu ajoutes d'autres alias dans `demo-users.csv`, migrer et vérifier **chaque** boîte : `09-Check-Dns-Cutover.ps1` contrôle toute la liste. Recopier le CSV sur le poste avant cette vérification.

## 6. Bascule MX/Autodiscover une fois toutes les boîtes en ligne

Sur le **poste Windows**, lancer le contrôle de tous les utilisateurs de démo synchronisés, et afficher les DNS publics autoritatifs de la **zone parente** `les2minutesducloud.com` et les valeurs cibles du sous-domaine :

```powershell
pwsh -File .\scripts\09-Check-Dns-Cutover.ps1 -AdminUpn 'admin@votretenant.onmicrosoft.com'
```

Quand tous les lots sont `Completed`, les licences attribuées et la remise/réception cloud testée, modifier **chez ton fournisseur DNS public** : MX vers `publicDns.m365MxTarget`, retirer l'ancien MX local, remplacer `autodiscover.<mailDomain>` par un CNAME vers `autodiscover.outlook.com`, ajuster SPF (et DKIM/DMARC). Garder le domaine vérifié. Puis :

```powershell
pwsh -File .\scripts\09-Check-Dns-Cutover.ps1 -AdminUpn 'admin@votretenant.onmicrosoft.com' -Verify
```

En cas de propagation DNS, patienter et vérifier les réponses des serveurs autoritatifs ; ne pas couper Exchange tant que l'ancien MX peut encore être utilisé. Pour les **clients internes**, sur **DC01** retirer la zone d'hôte `autodiscover.<mailDomain>` créée par le lab, puis sur **EXCH01** dans EMS vider le SCP Autodiscover, afin que les postes du domaine utilisent le CNAME Microsoft 365 :

```powershell
.\scripts\10-Finalize-Internal-Dns.ps1 -PublicCutoverVerified   # Sur DC01
.\scripts\11-Clear-Exchange-SCP.ps1 -DnsCutoverVerified      # Sur EXCH01 / EMS
```

Après contrôle des clients, des flux et d'absence de relais SMTP local, supprimer l'exposition publique Exchange depuis le **poste Windows** :

```powershell
pwsh -File .\scripts\Disable-Exchange-Ingress.ps1 -DnsCutoverVerified
```

Le **DNS AD reste DC01** et Entra Connect continue de synchroniser les identités. La gestion des attributs Exchange des comptes synchronisés reste locale tant qu'elle n'est pas transférée par une procédure Microsoft distincte. Ne pas désinstaller le dernier Exchange en se fondant seulement sur le changement de MX.

## Vérification et nettoyage

Le fonctionnement de bout en bout exige **abonnement, tenant, domaine vérifié, ISO et authentifications administrateur** ; il n'est pas testé par une simple revue de scripts. Avant suppression, traiter les objets synchronisés et la configuration hybride du tenant. Détruire les ressources avec **le même state Terraform** et les mots de passe récupérés par DPAPI, après examen du plan :

```powershell
pwsh -File .\scripts\Deploy-Lab.ps1 -Destroy
```

Commande destructive à adapter et vérifier avant exécution. Ce kit n'est pas destiné à une forêt ou à un tenant de production.

## Documentation Microsoft

- [HCW](https://learn.microsoft.com/en-us/exchange/hybrid-configuration-wizard), [options](https://learn.microsoft.com/en-us/exchange/hybrid-configuration-wizard-options), [déploiement hybride](https://learn.microsoft.com/en-us/exchange/exchange-hybrid)
- [Extended Protection](https://learn.microsoft.com/en-us/exchange/plan-and-deploy/post-installation-tasks/security-best-practices/exchange-extended-protection), [prérequis Exchange](https://learn.microsoft.com/en-us/exchange/plan-and-deploy/prerequisites), [virtualisation Azure](https://learn.microsoft.com/en-us/exchange/plan-and-deploy/virtualization)
- [Entra Connect](https://learn.microsoft.com/en-us/entra/identity/hybrid/connect/how-to-connect-install-prerequisites), [filtrage OU](https://learn.microsoft.com/en-us/entra/identity/hybrid/connect/how-to-connect-sync-configure-filtering), [migration hybride](https://learn.microsoft.com/en-us/exchange/hybrid-deployment/move-mailboxes)
