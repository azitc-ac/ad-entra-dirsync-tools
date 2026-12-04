# DirSync

Alles, was zwischen Active Directory und Entra ID vermittelt: die Umstellung von Anmeldenamen,
der Anker für die Synchronisation, die Aufnahme neuer Computer in die Sync-Gruppe und die Anmeldung über
Pass-through Authentication.

## Set-UpnMailAndProxy.ps1

Stellt `userPrincipalName`, `mail` und `proxyAddresses` auf eine neue Domäne um – oder gleicht
den UPN an die vorhandene Mailadresse an. Der eigentliche Wert liegt im Ablauf: **vier Modi, die
nacheinander laufen, mit Rückweg.**

```powershell
.\Set-UpnMailAndProxy.ps1 -Mode CreateInput -SearchBase 'OU=Users,DC=example,DC=com' -OutputCsvPath .\kandidaten.csv
.\Set-UpnMailAndProxy.ps1 -Mode Plan    -InputCsvPath .\kandidaten.csv -TargetDomain 'neu.example.com' -PlanCsvPath .\plan.csv
.\Set-UpnMailAndProxy.ps1 -Mode Apply   -PlanCsvPath .\plan.csv -StateCsvPath .\zustand.csv
.\Set-UpnMailAndProxy.ps1 -Mode Restore -StateCsvPath .\zustand.csv
```

| Modus | Was passiert |
|---|---|
| `CreateInput` | Kandidaten auswählen und als CSV ablegen (optional) |
| `Plan` | **Nur lesen.** Berechnet, was sich ändern würde, und schreibt den Plan als CSV |
| `Apply` | Wendet einen Plan an und schreibt dabei den Vorzustand in eine Zustands-CSV |
| `Restore` | Macht eine Zustands-CSV rückgängig |

Weitere Schalter: `-Scope` (`Both`, `UpnOnly`, `MailOnly`), `-UpnMode` (`Suffix` setzt eine neue
Domäne, `MatchMail` zieht den UPN auf die Mailadresse nach), `-LdapFilter` zum Eingrenzen und
`-SkipAdWideCollisionCheck`, wenn die Prüfung auf schon vergebene Namen in einem großen
Verzeichnis zu lange dauert.

Der Plan ist eine gewöhnliche CSV: Man kann Zeilen löschen, bevor man ihn anwendet. Damit lässt
sich eine Umstellung in kontrollierten Wellen fahren.

## Get-ImmutableIdForUpn.ps1

Beantwortet die Frage, die bei jedem Sync-Problem kommt: *Welcher Anker gilt für diesen
Benutzer?*

```powershell
.\Get-ImmutableIdForUpn.ps1 -PickOU
.\Get-ImmutableIdForUpn.ps1 -OU 'OU=Berlin,DC=example,DC=com' -OutFile .\anker.csv
.\Get-ImmutableIdForUpn.ps1 -OU '...' -IncludeAnchorDetails
```

Ohne `-OU` öffnet `-PickOU` eine Mehrfachauswahl. Standardmäßig wird ermittelt, welcher Anker
tatsächlich greift – `ms-DS-ConsistencyGuid`, wenn gesetzt, sonst `objectGUID`. Mit
`-ForceConsistencyGuid` bzw. `-ForceObjectGuid` lässt sich das eine oder andere erzwingen, mit
`-IncludeAnchorDetails` werden beide Werte samt Herkunft ausgegeben. `-Server` wählt einen
bestimmten Domänencontroller.

## Start-SyncAndWatch.ps1

Startet einen Sync-Zyklus von Entra Connect und zeigt die einzelnen Runs live in der Konsole an,
wie die Ansicht „Operations“ im Synchronization Service Manager: Connector, Run-Profil, Status,
Startzeit und Dauer, farbig nach Ergebnis. Am Ende kommt eine Zusammenfassung, Runs ohne
`success` werden gesondert gemeldet.

```powershell
.\Start-SyncAndWatch.ps1
.\Start-SyncAndWatch.ps1 -PolicyType Initial
```

- Auf dem Entra-Connect-Server ausführen. Ohne Adminrechte startet sich das Skript selbst neu
  mit erhöhten Rechten (UAC-Abfrage).
- Läuft schon ein Zyklus, startet es keinen zweiten, sondern beobachtet den laufenden.
- Im Staging-Modus gibt es einen Hinweis: Import und Synchronisation laufen, exportiert wird nichts.
- `-PollSeconds` (Standard 5) steuert das Abfrageintervall. Nach `-StartTimeoutSeconds` (120) ohne
  einen einzigen Run und nach `-TotalTimeoutMinutes` (60) insgesamt gibt das Skript mit einer
  Warnung auf. Der Sync selbst läuft dann weiter.

## Get-PTAAuthEvents.ps1

Zeigt, was der Pass-through-Authentication-Agent tatsächlich verarbeitet hat – gelesen aus dem
Sicherheitsprotokoll des Agent-Servers, gefiltert auf
`AzureADConnectAuthenticationAgentService.exe`, mit lesbaren Statustexten statt roher Codes.

```powershell
.\Get-PTAAuthEvents.ps1
.\Get-PTAAuthEvents.ps1 -Hours 24 -MaxEvents 500
```

Auf dem Server ausführen, auf dem der Agent läuft. Standard sind die letzte Stunde und 50
Ereignisse.

## Add-NewComputerToGroup.ps1

Gedacht, um mit Entra Cloud Sync und Device Sync sinnvoll mit Gruppen in den Scoping Filtern arbeiten zu können.
Nimmt neu angelegte Computerkonten automatisch in eine AD-Gruppe auf – ausgelöst durch das
Security-Event 4741 (Scheduled Task mit Event-Trigger, kein Polling). Gedacht für Umgebungen, in
denen eine Gruppe (Standard `SYNC-Devices-to-ENTRA`) bestimmt, welche Geräte nach Entra ID
synchronisiert werden: Ohne Aufnahme in die Gruppe bleibt ein neuer Computer in der Cloud unsichtbar.
Das Skript automatisiert nur diese Aufnahme; Scoping und Sync-Konfiguration bleiben außerhalb.

```powershell
.\Add-NewComputerToGroup.ps1 -CheckPol      # erzeugt die Audit-Policy das Event 4741?
.\Add-NewComputerToGroup.ps1 -CreateTask    # Setup: fragt Zielgruppe und OUs ab, delegiert, legt Task an, testet
.\Add-NewComputerToGroup.ps1 -RemoveGmsa    # mit -UseGmsa angelegtes gMSA samt Rechten aufräumen
```

- Event 4741 entsteht nur auf dem DC, der das Konto anlegt → Task auf **jedem** DC einrichten.
- Der Task läuft als SYSTEM; das Computerkonto des DC bekommt Schreibrecht auf `member` der Gruppe.
  Alternativ `-UseGmsa` (braucht KDS-Root-Key und „Log on as a batch job“).
- `-OuDn "DN1;DN2"` beschränkt auf Computer aus diesen OUs (inkl. Unter-OUs); Trenner `;`, da DNs
  Kommas enthalten. Geprüft wird der Ort zum Zeitpunkt des Events.
- Der Trigger reicht den Kontonamen per `ValueQueries` durch; das große Security-Log wird nicht
  durchsucht. gMSAs lösen ebenfalls 4741 aus und werden übersprungen.
- Log: `%ProgramData%\ADWeb\Add-NewComputerToGroup.log`

### Add-NewComputerToGroup im Detail

**Auslöser:** Security-Event **4741** („Computerkonto erstellt“) entsteht nur auf dem DC, der das
Konto angelegt hat – deshalb braucht jeder DC seinen eigenen Task. Voraussetzung ist die
Audit-Subkategorie „Computer Account Management“ (Success); `-CheckPol` prüft die *effektive*
Policy (`AuditQuerySystemPolicy`), nicht nur die Konfiguration.

**Task-Konto SYSTEM (Standard):** Das Schreibrecht auf `member` der Zielgruppe bekommt das
**Computerkonto des DC** (z. B. `DC01$`) per ACE auf der Gruppe. Damit braucht es kein Passwort,
keinen KDS-Root-Key und kein Recht „Log on as a batch job“. Der Preis: Jeder Prozess, der als
SYSTEM auf dem DC läuft, kann diese Gruppe ändern – auf einem DC hat SYSTEM ohnehin weitergehende Rechte.

**Task-Konto gMSA (`-UseGmsa`):** Das Setup legt das gMSA an (KDS-Root-Key,
`PrincipalsAllowedToRetrieveManagedPassword`), gibt ihm Schreibrecht auf `member` der Gruppe,
Leserecht aufs Security-Log (Event Log Readers) und Schreibrecht auf den Log-Ordner. Das Recht
„Log on as a batch job“ muss per GPO vergeben sein; das Skript prüft es nur
(`secedit /export /areas USER_RIGHTS`, einschließlich `SeDenyBatchLogonRight`) und ändert keine GPO.
Fehlt das Recht effektiv, startet der Task nicht: Task Scheduler meldet 0x80070569, das
Security-Log Event 4625 mit Status 0xC000015B („Anmeldetyp nicht gewährt“). Das kann auch dann
auftreten, wenn die `secedit`-Prüfung das Recht als vorhanden ausweist – deshalb ist SYSTEM der
Standard. `-RemoveGmsa` räumt ein so angelegtes gMSA samt Rechten wieder auf (ACE,
Gruppenmitgliedschaften, Ordner-ACL; der KDS-Root-Key bleibt).

**Weitere Details:**
- **Event 4741 gibt es auch für gMSAs.** Das Skript prüft per `Get-ADObject` die objectClass
  `computer` und überspringt alles andere.
- **Kein Durchsuchen des Security-Logs im Normalfall.** Auf großen Security-Logs dauert die Suche
  nach 4741 leicht Minuten. Der Trigger reicht deshalb `TargetUserName` per `ValueQueries` an den
  Task durch (`-ComputerSam "$(TargetUser)"`); nach der Registrierung prüft das Skript per
  `Export-ScheduledTask`, dass diese Definition wirklich im Task steht. Die Log-Suche bleibt als
  Nachhol-Weg (Aufruf ohne `-ComputerSam`, Zeitraum `-LookbackMinutes`).
- **Testlauf nach dem Setup.** `Test-TaskRun` wartet auf den echten Start und wertet die
  Ergebniscodes aus (0x41303 = noch nie gelaufen, 0x41301 = läuft, 0x80070569 = Anmeldetyp nicht
  gewährt). Beim manuellen Start des Tasks prüft ein Selbsttest Log-Zugriff, OUs und Schreibrecht
  per Probe (vorhandenes Mitglied erneut hinzufügen). Das ist **kein** vollständiger Nachweis; den
  liefert erst das erste echte neue Gerät (Logzeile `ADD <name>$ -> <Gruppe>`).
- **`;` als Trenner bei `-OuDn`:** Array-Parameter kommen über `powershell -File` als ein einziger
  String an, und DNs enthalten selbst Kommas.
- **Security-Log verkleinern:** Die maximale Größe lässt sich per `wevtutil sl Security /ms:<Bytes>`
  senken; eine bereits größere Datei schrumpft erst beim Archivieren und Leeren
  (`wevtutil epl` / `wevtutil cl`), nicht durch die Einstellung allein.

## Voraussetzungen

Windows PowerShell 5.1. `Set-UpnMailAndProxy` und `Get-ImmutableIdForUpn` brauchen das Modul
`ActiveDirectory`.
`Get-PTAAuthEvents` läuft auf dem Agent-Server und braucht Leserecht auf dem Sicherheitsprotokoll.
`Start-SyncAndWatch` läuft als Administrator auf dem Entra-Connect-Server (Modul `ADSync`).
`Add-NewComputerToGroup` läuft als Administrator auf jedem DC (AD-DS-Rolle, Audit „Computer Account Management“).
