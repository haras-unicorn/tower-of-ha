# What the tests show

This page lists, per service, what its tests show that it does, beyond its units
running. It was written on 2026-11-24 in step 7 of the [plan](./plan.md), from
reading every test.

Each service has three parts:

- **Shows:** what the tests check that the service does.
- **Holes:** behavior that no test checks yet. Step 8.3 fills these.
- **Failover:** whether a test stops a copy of the service and checks that the
  others take over. Where none does, the faults of step 8.1 cover it. High
  availability means both failover and distribution: when one machine goes down,
  the service still answers and still has the same data.

Every test also runs the invariant checks (`src/nix/test/invariants.nix`), so
they are not repeated here. A contract test is listed under the service that
implements the contract.

## In short

- Every test has a tier. Tier 1 checks the happy path and runs on every change,
  tier 2 holds the fault tests, and tier 3 the VM tests, which both run before a
  release.
- Since step 8, every service that holds data has a fault test per fault, named
  after its test with `-kill`, `-split` or `-freeze` at the end. Each one hits
  every server in turn: it kills the machine, cuts it off from the others, or
  stops it like in a long pause. Then it checks that the service still answers
  and that what was written is still there. Where a service below says that its
  test kills every server once, the split and the freeze do the same with their
  fault. DNS, time, Prometheus and Alertmanager are left out on purpose.
- Since step 8.4, four more faults hit the cluster as a whole. `-majority` kills
  more than half of the servers at once; the rest must refuse writes, and once
  enough are back, writes work again. `-restart-oldest-first` and
  `-restart-oldest-last` shut every server down cleanly, one after the other,
  then boot them again one at a time, with the server that has the oldest data
  first or last; nothing old may take over. `-rolling` restarts one server after
  the other, like a deploy, and waits until the cluster is redundant again
  before the next one. Every confirmed write must still be there after each.
- The weakest tests only show that units start: geoclue, NetworkManager, the
  Forgejo runner, and OpenBao beyond its contract.
- `services-patroni-init` runs the same script as `services-patroni`, so it
  checks nothing about the init of its own.
- Most holes are a second step of a contract: a login after the OIDC discovery,
  git over SSH next to HTTPS, an app that may not read what another app wrote.

## Alertmanager

Tests: `contracts-alerts-alertmanager`,
`contracts-alerts-chat-matrix-alertmanager-receiver`,
`services-matrix-alertmanager-receiver`.

- **Shows:** an alert that every copy of Prometheus fires is held once by the
  alerts API. An alert arrives as a message in the room of the `alerts` chat
  app, and the users of `toh.capabilities.alerts-chat.invite` are invited into
  it. In the contract, the bridge runs on machines without Alertmanager, and an
  invited chat user joins the room and reads the alert there.
- **Holes:** none for the room. The test lifts the login rate limit of Synapse,
  see the to-do about logins of chat apps.
- **Failover:** none. Nothing checks that an alert is still sent once after one
  copy stops.

## Authelia

Tests: `contracts-oidc-authelia`, `services-authelia`.

- **Shows:** the discovery document names its issuer, a registered client with
  its secret can push an authorization request, and with a wrong secret it is
  turned away. The health endpoint answers through the proxy on every machine. A
  user from LLDAP logs in through Authelia's own API on one machine, and the
  session holds on every machine; a wrong password is turned away.
- **Holes:** none. The login is Authelia's API and not a browser, so the OIDC
  login of an app, with its redirect and consent, is not run.
- **Failover:** since step 8, the OIDC contract kills every server once, and the
  client still pushes its authorization request each time.

## Backup

Tests: `services-cli-backup-database`, `services-cli-backup`.

- **Shows:** on the cluster of Patroni, `toh backup database` streams every
  database into a restic repository and reads every dump of it again;
  `toh backup list` lists it. `toh restore database` brings back the rows of one
  database after they are deleted, and every database after one is dropped. On a
  cluster of Patroni, Garage and CephFS, `toh backup` backs up all three as one
  backup, and `toh restore` brings back a row, an object and a file that
  changed, and deletes an object and a file that came after the backup.
- **Holes:** the CLI runs as root on a machine of the cluster, so no test shows
  a user that is not root, who mounts through the `fusermount3` of the system,
  nor a device outside the cluster that reaches Ceph over the VPN. No restore
  runs while an app writes, no backup goes to a repository outside the machine
  of the CLI, and no restore of one bucket or one folder runs alone.

## CephFS

Tests: `contracts-filesystem-cephfs`, `services-cephfs`,
`services-cephfs-mount`, and the VM test `services-cephfs-kernel-mount`.

- **Shows:** the cluster is healthy apart from clock skew. A file written on one
  machine is read on every other, through the FUSE mount, and through the kernel
  mount in the VM test. In the contract, a second client reads what the first
  wrote.
- **Holes:** none beyond failover.
- **Failover:** since step 8, the filesystem contract kills every server once,
  after every placement group is clean and a metadata server stands by. What the
  clients wrote before and after each kill is still there. When the active
  metadata server dies, that takes up to about two minutes (see the
  [design](./design.md#decisions)), and the test waits for it.

## Chrony

The client of Chrony keeps the clock of a machine, and `chronyd` serves time on
top of it.

Tests: `contracts-time-chronyd`, `services-chrony-client`, and the VM test
`services-chrony-client-clock`.

- **Shows:** every serving machine answers over NTP. `toh-time-synchronized` and
  a service that depends on it go down and come back when chronyd is stopped,
  gets SIGTERM, or gets SIGKILL. In the VM, a clock that is off by an hour is
  set right.
- **Holes:** none.
- **Failover:** none across machines, only the restarts above.

## CLI

Tests: `services-cli`, `services-cli-secrets-generate`, `services-cli-deploy`,
`services-cli-status`, `services-cli-status-cluster`.

- **Shows:** `toh` runs. `toh secrets generate` runs cryl on the specification
  that the flake of a checkout gives, and its secret lands in the checkout. The
  user of the cluster is in `wheel` with a password set, and Nix trusts the
  signing key of the cluster. A dry run of `toh deploy` and of `toh install`
  reads their secrets and plans their changes. `toh status` finds its machine
  degraded with the unit that failed, a backend that answers its health check
  healthy, and one with nothing behind it not. On the cluster of the alerts
  contract, it lists the alert that fires, finds a machine without sshd
  unreachable, and passes health checks over HTTPS and over TCP with TLS that
  want its own certificate; with the alerts down, it says so and still shows the
  machines. Other tests use its commands: `toh ldap`, `toh s3`, `toh database`,
  `toh kv`, `toh shell` and `toh email`.
- **Holes:** left to step 10, which rewrites the CLI. Install and deploy run
  only dry: nothing builds an image, writes into it with `debugfs`, or copies,
  signs and switches a system. The workflows of step 13 do. Signing for real
  needs the private key from OpenBao, which `toh secrets publish` puts there,
  see OpenBao.

## CoreDNS

Tests: `contracts-dns-coredns`, `services-coredns`, `services-coredns-relays`.

- **Shows:** it answers the node name of a machine with its address, without
  `/etc/hosts`. It forwards a zone it does not own to the server above it. Every
  other test resolves service names like `*.service.toh` through it. Service
  names point only at relays whose Envoy is ready, and a machine gets its own
  relay as `127.0.0.1`, which no other machine gets.
- **Holes:** none.
- **Failover:** not a goal of step 8. `services-coredns-relays` kills a relay
  and checks that its address leaves the answers and comes back after a revive.

## ddns-updater

Tests: `services-ddns-updater-duckdns`, `services-ddns-updater-cloudflare`.

- **Shows:** it gets the public address from a fake IP service and sends it,
  with the domain, to a fake DuckDNS or Cloudflare API, and when the address
  changes it sends the new one.
- **Holes:** none.

## EasyTier

Tests: `contracts-vpn-easytier-mesh`, `contracts-vpn-easytier-relay-proxy`,
`contracts-vpn-easytier-relay-punch`.

- **Shows:** five machines on one network reach each other over the VPN. Two
  homes behind NAT reach each other through a relay. With hole punching, the
  traffic goes straight between the homes and keeps going after the relay is cut
  off.
- **Holes:** none.

## Element

Test: `services-element`.

- **Shows:** every machine serves the page through the proxy, and its config
  names the chat and turns off integrations.
- **Holes:** none. It is static files.

## Envoy

Tests: `contracts-proxy-envoy` and its ten `balancing` variants.

- **Shows:** it routes by host, also with a port in the host header, by path
  prefix, by a regular expression that must match the whole path, and by
  priority. It spreads requests over every backend, leaves out a stopped one and
  takes it back, for HTTP, HTTPS and TCP with TLS ended, ended and started
  again, or passed through, and with every kind of health check.
  `services-prometheus` reads its stats on every machine. The stats port serves
  only the stats: the paths of the admin interface behind it that read the
  config or change and stop the proxy are closed to other machines.
- **Holes:** none.
- **Failover:** the balancing variants stop backends, not Envoy itself.

## etcd

Test: `services-etcd`.

- **Shows:** the health endpoint answers over TLS with a client certificate, and
  turns away a client without one. All three members are started. The Samba and
  Synapse tests use its leases (`toh.capabilities.leasing.apps`) and move the
  holder.
- **Holes:** none.
- **Failover:** since step 8, `services-etcd` kills each member once. A key one
  member writes is read on another, before and after each kill.

## Falco

Tests: `services-falco`, and the VM test `services-falco-alerts`.

- **Shows:** its metrics can be read over the network. In the VM, reading
  `/etc/shadow` becomes an alert in Alertmanager.
- **Holes:** none that a container can show.

## Forgejo

Tests: `contracts-git-forgejo`, `services-forgejo`.

- **Shows:** an app makes a repository by pushing to it over HTTPS with its
  password, and clones it back. In `services-forgejo` the app also adds an SSH
  key through the API and clones the repository over SSH through the proxy, and
  a workflow in the repository runs on one of the runners and succeeds. A person
  added to LLDAP logs in through Authelia with a password and a TOTP and gets a
  Forgejo account.
- **Holes:** none that a container can show.
- **Failover:** none.

## Garage

Tests: `contracts-s3-garage`, `services-garage`.

- **Shows:** an app puts and gets an object with its own key, and the key of a
  second app can neither read, write nor list its bucket, nor the other way
  round. Each machine puts an object, and every machine gets all of them.
- **Holes:** none.
- **Failover:** since step 8, the S3 contract kills every server once. Every
  object put before and after each kill can still be got.

## geoclue

Test: `services-geoclue`.

- **Shows:** its units start, and the static location from its secret is in
  `/etc/geolocation`, readable by geoclue.
- **Holes:** it answers a client with that location. In a container the client
  never gets an answer from geoclue over D-Bus, so this needs a VM test.

## journald

Test: `services-journald`.

- **Shows:** the size and age limits are in its config.
- **Holes:** none. The limits are all the module sets.

## LLDAP

Tests: `contracts-ldap-lldap`, `services-lldap`.

- **Shows:** an app binds with its own name and password and finds itself. The
  health endpoint answers, the admin finds itself, and a user added on any
  machine is found from every machine. An app with read-only permission is
  refused the password of the admin and adding a user, the only changes LLDAP
  takes over LDAP.
- **Holes:** none. LLDAP lets every user change their own password, so an app
  may too; the test does not try it, since the app binds with it.
- **Failover:** since step 8, the LDAP contract kills every server once. The app
  still binds and finds itself each time.

## Maddy

Tests: `contracts-email-maddy`, `services-maddy`.

- **Shows:** an app sends a mail to itself over submission with TLS and finds it
  over IMAP, and sends one to another app, which finds it in its own inbox. An
  app that sends as another app is refused. `services-maddy` lists the envelopes
  with the CLI.
- **Holes:** none.
- **Failover:** since step 8, the email contract kills every server once. Every
  mail sent before and after each kill is found over IMAP.

## NetworkManager

Test: `services-networkmanager`.

- **Shows:** only that NetworkManager and nftables are enabled.
- **Holes:** anything it does. A container may not be able to show more.

## node exporter

Test: `services-node-exporter`. `services-prometheus` also counts every machine
in its `node` job.

- **Shows:** its alerts fire: a disk or the memory almost full, with the ratios
  set so every machine counts as almost full, and a unit that failed.
- **Holes:** none for the alerts. Whether they reach the chat is the
  Alertmanager test.

## OpenBao

Tests: `contracts-secrets-openbao`, `services-openbao`,
`services-openbao-login`, `services-openbao-publish`.

- **Shows:** with the token its machine fetched, the `bao` CLI writes and reads
  the secret of that machine through the proxy. `services-openbao` checks that
  the units run and that the first token fetch did not fail. In
  `services-openbao-login`, the admin of LLDAP logs in with `toh login`, through
  the LDAP login of OpenBao, gets the admin policy, and `bao` finds the token
  the CLI kept. In `services-openbao-publish`, `toh secrets publish` refuses to
  run without yes when nobody can answer, then copies the sops files of a
  checkout, encrypted to a master key, into OpenBao and deletes the folder of a
  machine the cluster does not have; the cluster value reads back, and a machine
  reads its own age key with its own token, as it does at boot.
- **Holes:**
  - the token refresh, which would catch the timer bug in the plan,
  - a machine cannot read the secret of another,
  - OpenBao comes back after a restart.

  These go with the [parked](./plan.md#parked) OpenBao fixes.

- **Failover:** since step 8, the secrets contract kills every server once.
  Every secret written before and after each kill can still be read.

## OpenSSH

Tests: `services-openssh`, `services-openssh-cli-command`,
`services-openssh-cli-copy`, `services-openssh-cli-session`.

- **Shows:** sshd is enabled without root, password or keyboard-interactive
  login, and a client that offers no key is turned away with only publickey
  left. `toh shell command` and `toh shell copy` work between two machines, and
  `toh shell` opens a shell on the other machine that runs what is typed.
- **Holes:** none. Until now the test defaults turned on root and password
  login, a leftover of a debugging backdoor that is gone, so every test now runs
  sshd with the settings of the module.

## Patroni

Tests: `contracts-database-patroni`, `services-patroni`,
`services-patroni-init`, `services-patroni-cli`.

- **Shows:** an app connects over TLS with full verification and its own
  certificate, finds the table its init script made, writes a row and reads it
  back, and gets the locale it asked for. The health endpoint answers through
  the proxy, `patronictl list` works, and `toh database` reads the table of
  inits; without arguments it opens a session of usql that logs in. The test
  types nothing into it, because the line editor of usql waits for an answer
  from the terminal that `script` never gives. The init runs its SQL scripts,
  systemd units and Nushell scripts once in the whole cluster, in that order,
  and records its hash as completed; running it again on another machine runs
  nothing.
- **Holes:** resuming an init that failed halfway, from the step that failed.
- **Failover:** since step 8, the database contract kills every server once, the
  primary among them. Every write the app had confirmed is still there, and the
  app writes again through the proxy. The killed server comes back.

## PKI

Test: `pki`.

- **Shows:** the certificate folder is not empty.
- **Holes:** none in practice. Every TLS client of every other test needs the
  ToH CA in the bundle.

## Prometheus

Tests: `contracts-metrics-prometheus`, `services-prometheus`.

- **Shows:** a metric of a machine that runs no collector comes back at the
  query address. Every machine is counted once in every job (`node`, `envoy`,
  `prometheus`, `thanos-query`).
- **Holes:** none.
- **Failover:** yes. The count stays right after one copy stops.

## Samba

Tests: `contracts-share-samba`, `services-samba`.

- **Shows:** what an app writes, a second client reads. A file put through the
  proxy turns up in the CephFS mount of every machine. A user share can be
  added. Only one smbd runs at a time.
- **Holes:** none.
- **Failover:** when the holder of the lease stops cleanly, another machine
  starts smbd and serves the share. Since step 8, the share contract kills every
  server once, and the second client reads every file put before and after each
  kill. When the machine of smbd is killed, the next smbd waits for CephFS to
  free the dead machine's mount, about a minute.

## SSSD

Test: `services-sssd`.

- **Shows:** a user added to LLDAP on any machine is a system user on every
  machine (`getent` and `id`). PAM through SSSD lets that user in with the LLDAP
  password and turns away a wrong one.
- **Holes:** none past the login itself; the test uses a PAM service of its own,
  because the login service of a test container lets root in without asking.

## Synapse

Tests: `contracts-chat-synapse`, `services-synapse`,
`services-synapse-federation`.

- **Shows:** an app writes a message and a second client reads it. The main
  process uses Redis, and its replication listener answers through the proxy.
  Workers answer client and federation requests, and the main process does not.
  A user of the cluster and a user of an outside server read each other in one
  room, and the server well-known file names the cluster.
- **Holes:** none past these.
- **Failover:** yes. When the holder of the lease stops, the main process moves,
  and Redis, replication and the workers work again. Media uploaded before the
  move can still be downloaded, and messages still go both ways with the outside
  server, so every machine signs with the same key.

## Valkey

Tests: `contracts-kv-valkey`, `services-valkey`.

- **Shows:** an app sets and gets a key under its prefix, over TLS with its own
  certificate and user. The CLI pings it on every machine, also in a session of
  `toh kv`, and every machine is either the primary with a replica or a replica
  that follows it. The ACL keeps an app to its database and to the keys and
  channels of its prefix, and refuses it the commands that flush every key, read
  the config or rewrite users.
- **Holes:** none. Synapse uses no key prefix, but its channels, which have no
  database, are kept to the ones named after its server.
- **Failover:** since step 8, the kv contract kills every server once, the
  primary among them. Sentinel picks a new primary, a server that comes back
  follows it, and every key the app wrote is still there. The app writes
  plainly, like the apps do, and the kill comes only after the lag of
  `toh.services.valkey.replicaMaxLag`: Valkey replicates after it answers, so
  the writes of the last seconds before the primary died can be lost (see the
  [design](./design.md#decisions)). Forgejo, Synapse and Authelia can lose that
  much of their cache, sessions, queue and worker messages. A primary that is
  split off from the others still says yes to writes for that long, and loses
  them once the split heals and it follows the new primary, so the write during
  a split waits it out (`toh.test.faults.splitLag`). A server that comes back
  follows the new primary only once Sentinel turns it into a replica and it
  synced, about ten seconds after it comes back. If the primary goes away before
  that, Sentinel may promote the server that has not caught up, and what that
  server missed is lost. So the faults wait until the primary streams to every
  other server before the next one.
