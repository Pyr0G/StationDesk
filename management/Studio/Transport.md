# Management server connections

## What switches automatically

Reserve the management server's Ethernet and Wi-Fi IPv4 addresses. Register both in the same event, then enroll the wired station with both addresses. An existing single-address event still works when that address is on an eligible interface. A different Wi-Fi address needs to be added to the event and approved on each station. Avoid guest Wi-Fi with client isolation.

The dashboard checks active adapters and the roster for every request. It prefers Ethernet and accepts Wi-Fi only on the reserved wireless address. Each OpenSSH connection binds to that source address. The station remains wired. The roster, firewall and host keys never change during a switch.

If a read cannot connect, the dashboard checks the current addresses again and can retry once through the other approved interface. A successful Wi-Fi fallback gets a 30-second preference for that seat before Ethernet is tried again. Disconnecting either adapter takes effect on the next request. The successful reading reports its actual SSH source address. The list of available adapters by itself does not establish reachability.

Only status, diagnostics, readiness, game version checks, hardware inventory, Windows scans, job history and the certificate check qualify for retry. A host key mismatch, authentication error, invalid response or interrupted action always stops. If a link drops during a message, game request, configuration change or power action, inspect the station before repeating it.

## Interactive work

Select one idle PC for SSH or SFTP. Check the seat, address and full fingerprint in the warning. These sessions grant administrator access, and match protection cannot restrict commands or transfers. Choose **Confirm** or press **Enter** to proceed. Press **Esc** if anything differs.

SSH and SFTP open native interactive consoles. Close the session before changing networks. A running terminal cannot move its existing connection onto a different address. A new session selects from the currently available interfaces. SFTP starts in the Transfers folder, away from the operator key.

RDP checks the station certificate thumbprint through authenticated SSH, then repeats the check before opening Windows Remote Desktop. Compare the certificate shown by Windows and cancel if it differs. Windows chooses the RDP route. Both event addresses must be allowed on the station. A new RDP session may interrupt the local player. Keep it for idle stations.

The Server reports the mean round-trip time of replies to three ICMP probes and the percentage without replies when at least one succeeds. Windows chooses the ICMP route. If there are no replies, the Server times one TCP connection to port 22 on the successful SSH route, with a 300 ms timeout. The probe sends no credentials or application data. In this case ICMP loss is unavailable. If neither measurement succeeds, latency is also unavailable. Monitoring labels the method and keeps the two series separate. Game server latency requires separate measurement.

Fix 11 configures the StationDesk-Management-ICMPv4 inbound rule during Client setup or station enrollment. It allows only IPv4 echo requests (type 8, code 0) on the enrolled Ethernet interface and local address, from the exact wired and optional Wi-Fi management addresses already allowed for SSH. StationDesk checks both the saved and effective rules. The Client updates the rule when changing operator addresses and removes it during withdrawal. If setup reports a ping warning, check the enrolled adapter and local firewall policy. Avoid enabling a network-wide ping exception.

## Validation

The offline transport test uses generated identities and simulated SSH, ICMP and terminal responses. It covers wrong identities, interface changes, retries, command restrictions, message encoding, v3 compatibility, sensor ranges and audit privacy. It does not open real connections.

For acceptance, verify one idle station with both adapters active, disconnect Ethernet and refresh, then reconnect Ethernet and disconnect Wi-Fi. Compare the successful source address at each step. Test SSH and SFTP in fresh sessions, confirm the certificate before an authorized RDP session, and repeat the roster check across the room. A legacy seat may return basic status or a message receipt. Install the matching StationDesk client and verify its identity before managing games, servicing or power. A stored endpoint on an old station cannot authorize a new Join.
