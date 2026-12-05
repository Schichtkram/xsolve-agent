# xSolve Monitoring Agent

Installationsskript und signierte Programme für den Agent des xSolve Monitorings.
Hier liegt kein Geheimnis: Eingerichtet wird ein Gerät nur mit einem Code aus der Oberfläche,
der 24 Stunden und nur einmal gilt. Das Skript prüft die Signatur des Programms vor der Installation.

    curl -fsSL https://raw.githubusercontent.com/schichtkram/xsolve-agent/main/i | sudo bash

Wird automatisch aus dem (privaten) Hauptprojekt erzeugt. Bitte hier nichts von Hand ändern.
