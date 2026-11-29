# Blue M365 Infrastructure — démo Exchange vers Microsoft 365

Ce laboratoire déploie trois VM Windows Server 2022 dans Azure, installe Active Directory, Exchange Server Subscription Edition (SE) et Microsoft Entra Connect Sync, puis fait une **démo du Hybrid Configuration Wizard (HCW)** avec le Hybrid Agent et une migration de boîte aux lettres. Les authentifications des assistants Microsoft restent interactives. Aucun mot de passe ni média Exchange n'est versionné.

> **Scénario** : un domaine AD, un tenant Microsoft 365 commercial et **Modern Minimal Hybrid**. Ce mode déploie HCW, l'endpoint de migration et le déplacement MRS. Les connecteurs SMTP et la coexistence complète (free/busy) exigent une extension décrite plus bas.

## Architecture

| Ressource | Rôle | Valeur |
| --- | --- | --- |
| DC01 | AD DS, DNS, OU `DemoUsers` | `10.42.0.10`, `Standard_D2s_v5` |
| SYNC01 | Entra Connect, HCW et Hybrid Agent | `10.42.0.20`, `Standard_D2s_v5` |
| EXCH01 | Exchange SE, disque de données Premium | `10.42.0.30`, `Standard_E16ds_v5` (128 Gio RAM) |
| VNet | `10.42.0.0/16` ; serveur `10.42.0.0/24` | DNS Azure au départ, puis DC01 après promotion |
| Azure Bastion Basic | Accès RDP par portail Azure | IP publique sur Bastion seulement |
| NAT Gateway | Sortie HTTPS explicite | IP publique de sortie |

Les VM n'ont pas d'IP publique. Les disques système sont `Premium_LRS` ; la base et ses journaux sont sur le disque Exchange Premium de 256 Gio, monté en `E:`. Le disque temporaire Azure `D:` n'héberge aucune donnée Exchange. La file de transport et le pagefile sont sur le disque système Premium. La recommandation mémoire Microsoft pour le rôle Mailbox est 128 Gio : vérifier quota et **coûts** (trois VM, Bastion, NAT, disques) avant le lancement. Arrêter les VM n'arrête pas la facturation des disques, du NAT ni de Bastion.

## Préparation

1. Sur un **poste Windows**, installer PowerShell 7, Azure CLI avec Bicep, et lancer `az login`. Disposer des droits de création Azure et du quota VM en `francecentral`.
2. Prévoir un tenant Microsoft 365 **commercial**, un domaine SMTP public contrôlé et **vérifié dans le tenant**, des droits Global Administrator pour le premier HCW, un compte Exchange Organization Management, et les licences Microsoft applicables. Utiliser un tenant/une forêt de **démo dédiés** sans comptes `alice`/`bob` déjà synchronisés.
3. Se procurer l'ISO Exchange SE et les derniers SU/HU Microsoft ; installer les redistribuables Visual C++ 2012 et 2013 x64 sur EXCH01. Le [tableau officiel des builds](https://learn.microsoft.com/en-us/exchange/new-features/build-numbers-and-release-dates) indique `15.2.2562.57` pour Nov26SU au 29 novembre 2026. Télécharger Entra Connect Sync depuis **Microsoft Entra admin center**.
4. Copier `config/lab.example.json` en `config/lab.json` et renseigner au moins `azure.subscriptionId`, `mailDomain` (domaine vérifié), `adDomain` (exemple `ad.demo.example.com`), les noms et la région. `azure.prefix` accepte 2 à 12 caractères minuscules/chiffres. Le JSON n'inclut aucun secret et est ignoré par Git. La plage `10.42.0.0/16` est fixée dans le Bicep et dans les gardes du script de déploiement.

## 0. Déployer Azure

Depuis PowerShell 7 sur le poste Windows :

```powershell
Copy-Item .\config\lab.example.json .\config\lab.json
# Éditer config/lab.json, puis :
az login
pwsh -File .\scripts\Deploy-Lab.ps1
```

Le mot de passe administrateur local est demandé à l'exécution ; le script écrit un fichier temporaire à ACL restreinte et le supprime après le déploiement. Les opérations Azure sont **facturables**. Le DNS Azure initial permet de récupérer le code sur **DC01 avant sa promotion**, puis sur les autres VM, via Bastion. Télécharger l'archive de la branche publique :

```powershell
$url = 'https://github.com/Aldebarancloud/Blue_M365_Infrastructure/archive/refs/heads/feature/exchange-se-hcw-demo.zip'
Invoke-WebRequest $url -OutFile C:\lab.zip
Expand-Archive C:\lab.zip -DestinationPath C:\Lab -Force
Set-Location (Get-ChildItem C:\Lab -Directory | Select-Object -First 1 -ExpandProperty FullName)
Copy-Item .\config\lab.example.json .\config\lab.json
# Copier les mêmes valeurs de config/lab.json du poste Windows dans ce fichier local.
```

Les scripts `01` à `06` se lancent dans **Windows PowerShell 5.1 élevé** sur la VM désignée. Après fusion de la PR, utiliser la branche `main` dans l'URL de l'archive ; garder la même version de code sur les trois VM.

## 1. AD et jointure

Au premier déploiement, le VNet utilise le DNS Azure : on peut donc télécharger le code sur DC01 **avant** la création d'AD. Sur **DC01**, lancer `01-Initialize-Domain.ps1` en administrateur local. Saisir le mot de passe DSRM et laisser redémarrer la VM. **Relancer le script** après reconnexion pour ajouter le suffixe UPN, le redirecteur DNS Azure et l'OU. Revenir au **poste Windows** :

```powershell
pwsh -File .\scripts\Switch-Lab-Dns.ps1
```

Le script bascule le VNet vers le DNS de DC01 et met `azure.domainDnsReady` à `true` dans le `lab.json` local, pour que les redéploiements conservent le bon DNS. Redémarrer **SYNC01** et **EXCH01** pour renouveler leur configuration DNS. Ensuite, lancer séparément `02-Join-Domain.ps1` sur ces deux VM, fournir un compte AD autorisé et attendre les redémarrages. Les VM utilisent DHCP ; les IP privées statiques sont sur les NIC Azure. Le basculement DNS **doit précéder** les jointures au domaine.

## 2. Installer Exchange SE et créer les boîtes

Sur **EXCH01**, mettre à jour Windows, installer les deux redistribuables Visual C++ x64 officiels, monter l'ISO Exchange sur une lettre **autre que D: et E:** (par exemple G:). Avec un compte AD **Schema Admins + Enterprise Admins**, identifier le disque de données **neuf de 256 Gio (LUN 0)** avant de le formater :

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

`04` active MRSProxy et adapte **seulement EWS frontal** pour Extended Protection, comme exigé avec le Hybrid Agent. Vérifier le niveau SU/HU avec [Exchange HealthChecker](https://learn.microsoft.com/en-us/exchange/new-features/build-numbers-and-release-dates) : `Get-ExchangeServer` ne l'indique pas. Recontrôler EWS après toute mise à jour Exchange. `05` crée les comptes et boîtes `alice` et `bob` dans `DemoUsers`, sous le domaine SMTP vérifié. Si Setup échoue, consulter `C:\ExchangeSetupLogs`.

## 3. Entra Connect Sync sur SYNC01

Télécharger le MSI dans **Microsoft Entra admin center** et utiliser son assistant interactif sur SYNC01. Choisir **Custom**, la forêt du lab, **Password Hash Synchronization**, la fonctionnalité facultative **Exchange hybrid deployment**, et filtrer la synchronisation sur l'OU **`DemoUsers`** seulement. Ne pas synchroniser toute la forêt par défaut. Configurer l'**authentification par application** dans l'assistant : l'authentification héritée prend fin le 7 avril 2027. Vérifier `alice`/`bob` en objets **synchronisés** dans Entra et **MailUser** dans Exchange Online, sans boîte cloud créée prématurément. Puis :

```powershell
.\scripts\06-Check-Sync-And-HCW.ps1
```

## 4. Démo du Hybrid Configuration Wizard

Sur **SYNC01**, avec un compte Exchange **Organization Management** et administrateur local, ouvrir [le téléchargement officiel HCW](https://aka.ms/hybridwizard) dans Edge et lancer la dernière version. Pour la première configuration du tenant, s'authentifier côté Microsoft 365 avec un **Global Administrator**. Vérifier HTTPS sortant (agent et services 365), HTTPS et WinRM de SYNC01 vers EXCH01.

1. Choisir **EXCH01** comme Exchange local et le tenant commercial comme organisation cloud ; valider les connexions.
2. Choisir **Minimal Hybrid Configuration** et sélectionner `mailDomain` s'il est demandé.
3. Choisir **Use Exchange Modern Hybrid Topology**. L'assistant installe et enregistre le **Hybrid Agent sur SYNC01**.
4. Terminer par **Update** ; conserver le rapport HCW. Contrôler le service **Microsoft Hybrid Service**, `Get-MigrationEndpoint` dans Exchange Online (type `ExchangeRemoteMove`), et MRSProxy côté Exchange.

**Modern Minimal** configure le point MRS, sans connecteurs SMTP hybrides ni free/busy. Le Hybrid Agent n'achemine pas SMTP. La démo montre donc HCW et la migration, sans test d'acheminement de courriels Internet vers la boîte locale.

## 5. Migrer Alice vers Exchange Online

Vérifier `Get-Recipient alice@<mailDomain>` = `MailUser` côté Exchange Online. HCW indique le domaine de coexistence `<tenant>.mail.onmicrosoft.com`. Sur SYNC01, avec Exchange Online PowerShell :

```powershell
Install-Module ExchangeOnlineManagement -Scope CurrentUser
.\scripts\07-Start-Demo-Migration.ps1 -AdminUpn 'admin@votretenant.onmicrosoft.com' -CoexistenceDomain 'votretenant.mail.onmicrosoft.com'
.\scripts\08-Check-Migration.ps1 -AdminUpn 'admin@votretenant.onmicrosoft.com' -UserEmail 'alice@demo.example.com'
```

Le script reprend **l'endpoint créé par HCW** ; il ne crée pas un nouvel endpoint. Au statut `Synced`, finaliser dans **Exchange Admin Center > Migration**, ou avec `Complete-MigrationBatch -Identity BlueDemo-Alice` en session Exchange Online. Relancer `08` et attribuer la licence Exchange Online après migration dans le délai indiqué par Microsoft (au plus 30 jours). Pour une démo entièrement graphique, créer le lot **Remote move migration** dans EAC après HCW.

## Extension Full Hybrid

Pour montrer SMTP et free/busy, il faudra préparer une configuration **Modern Full** : certificat public tiers pour le transport, DNS/autodiscover/MX adaptés, publication contrôlée de TCP 25, IP publique de transport stable, contraintes Azure de SMTP, correctifs Exchange SE récents et application hybride dédiée. Ajouter ces ressources et leurs règles explicitement : le template de base ne publie pas EXCH01. Modern Hybrid ne couvre pas tous les scénarios (notamment Hybrid Modern Authentication). Voir la [matrice des options HCW](https://learn.microsoft.com/en-us/exchange/hybrid-configuration-wizard-options).

## Vérification et nettoyage

Le fonctionnement de bout en bout exige **abonnement, tenant, domaine vérifié, ISO et authentifications administrateur** ; il n'est pas testé par une simple revue de scripts. Avant suppression, traiter les objets synchronisés et la configuration hybride du tenant, retirer le Hybrid Agent via HCW si le tenant doit être conservé. Supprimer le groupe de ressources **seulement s'il est dédié au lab** :

```powershell
az group delete --name rg-blue-m365-demo --subscription <subscriptionId> --yes
```

Commande destructive à adapter et vérifier avant exécution. Ce kit n'est pas destiné à une forêt ou à un tenant de production.

## Documentation Microsoft

- [HCW](https://learn.microsoft.com/en-us/exchange/hybrid-configuration-wizard), [options](https://learn.microsoft.com/en-us/exchange/hybrid-configuration-wizard-options), [Hybrid Agent](https://learn.microsoft.com/en-us/exchange/hybrid-deployment/hybrid-agent)
- [Extended Protection](https://learn.microsoft.com/en-us/exchange/plan-and-deploy/post-installation-tasks/security-best-practices/exchange-extended-protection), [prérequis Exchange](https://learn.microsoft.com/en-us/exchange/plan-and-deploy/prerequisites), [virtualisation Azure](https://learn.microsoft.com/en-us/exchange/plan-and-deploy/virtualization)
- [Entra Connect](https://learn.microsoft.com/en-us/entra/identity/hybrid/connect/how-to-connect-install-prerequisites), [filtrage OU](https://learn.microsoft.com/en-us/entra/identity/hybrid/connect/how-to-connect-sync-configure-filtering), [migration hybride](https://learn.microsoft.com/en-us/exchange/hybrid-deployment/move-mailboxes)
