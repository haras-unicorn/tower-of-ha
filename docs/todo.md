# To do

What is left to do in the code. The coding style says such things become issues,
not `TODO` comments. They live here for now, because most of them get fixed in
the one big pull request (see the [design](./design.md#decisions)). The `TODO`
comments of the code were collected here on 2026-11-17 and taken out of the code
on 2026-12-01, so this list is the only place that holds them. When one is
fixed, its entry goes away.

They are sorted by the [plan](./plan.md) step that is likely to fix them.

## Step 2: Containers and service tests

Found while fixing the tests, not `TODO` comments.

- `src/nix/implementations/cephfs/default.nix`: `keyType` only changes the
  allowed ciphers. The keys still come from cryl, which the kernel test wraps to
  make aes keys.
- `src/nix/implementations/patroni/init.nix`: every Patroni machine runs the
  init at the same time, and when the `alter user ... with password` statements
  race (`tuple concurrently updated`), Postgres logs the failed statement with
  the superuser passwords into the journal.
- `src/nix/implementations/forgejo/apps.nu` and `init.nu`: the Forgejo CLI takes
  passwords and the OAuth client secret only as arguments, so they show up in
  the process list of the Forgejo machine while the init runs.
- `src/nix/test/secrets.nix`: cryl only reads the VM nodes of a test, through
  their `.config`, so it gets every machine with a `.config` that points back at
  it. Once cryl supports containers, drop that shim. That is a cryl issue first.

## Step 7: Behavior and invariant tests

- `src/nix/services/forgejo-runner/default.nix`: the job cache is off, because
  it listens on random ports on every address and its `host` setting does not
  move them. Turn it back on for speed once it can listen on localhost only.
- `src/nix/test/invariants.nix`: the sops file of a machine also holds what the
  machine made on the way to its own secrets (cert requests and configs, the
  `*-input.json` files, `age-public`, the listing of cryl). The `map` listing of
  cryl could name exactly the keys a machine uses, but its Nix type only takes
  absolute paths while the generator reads them relative to its working
  directory. Fix that in cryl first, then list the keys and turn on
  `toh.test.invariants.leastPrivilege.strict`.
- `src/nix/test/invariants.nix`: the TLS check only shows plain ports in the
  log. Turn on `toh.test.invariants.tls.strict` once every hop is TLS. It only
  tries TLS from the first byte and the STARTTLS of Postgres, so SSH and DNS
  show up too, and UDP is not checked.

## Step 8: Faults

- **The etcd patch.** `src/nix/services/etcd/default.nix` patches etcd so that a
  leader that was paused asks the cluster whether it still leads before it
  revokes the leases that ran out (see the plan, step 8.1). The patch is the
  commit of [etcd#22850](https://github.com/etcd-io/etcd/pull/22850), which
  fixes [etcd#22714](https://github.com/etcd-io/etcd/issues/22714). Once an etcd
  release in nixpkgs has that PR, delete the `fetchpatch` and the
  `overrideAttrs` there. If the PR changes before it lands, fetch its new
  commit. The patch leaves a small race: a leader paused right after the check
  still revokes when it wakes.
- **A rewind from a primary that is cut off hangs.** In a run of
  `contracts-secrets-openbao-split`, a Patroni replica rewound from the new
  primary, the test cut that primary off, and `pg_rewind` was still waiting on
  it two minutes later. Patroni gives the rewind no timeout. Look at it with the
  faults during recovery of step 8.4.
- **Synapse fails under load now and then.** On 2026-11-29
  `contracts-chat-synapse-restart-oldest-first` failed twice in runs of six
  tests at once and passed alone both times: once server2 did not shut down with
  no process left, once after 329 seconds of its budget of 900, with the log
  gone before anyone read it, because the run alone built the same test again.
  In the same sweep `contracts-chat-synapse-rolling` failed after 46 seconds
  with no log at all, so before its test ran. Read the log of the next failure
  before running the test again. It failed again on 2026-11-30, in a sweep of
  tier 2 with six jobs, after 238 seconds, and passed alone; its log was gone
  before anyone read it.
- **`services-forgejo` ran out of its budget once.** On 2026-11-29, alone, while
  the login source was still added after Forgejo started, it hit its 300 seconds
  before the login, with the runners getting 503 from Forgejo for a while. With
  the source added first it passed in time. If it happens again, see which wait
  took the time. It happened again on 2026-11-30, after 340 seconds in a sweep
  of tier 2 with six jobs, and it passed alone in 154; its log was gone before
  anyone read it.

## Step 9: Intermission

What the human finds wrong or weird while reading all the code, and the entries
from the rest of this list that get picked for the intermission. The first
entries are from the agent's read of 2026-11-30, which went through the shared
library, `meta`, Envoy, Valkey, Patroni, the users and apps modules of the
services, the faults, `dev test` and the init scripts closely, and the rest of
the tree only with searches.

### Repeated code

- **Retries in Nushell.** About 30 copies of the same loop
  (`for attempt in 1..$max_attempts`, `complete`, print, sleep) in 8 scripts,
  and the same `make error` and `handle error` pair, with a `try` around every
  step. The `retry` of the shared library in `src/nu/` replaces them, and plain
  errors replace the pair; the runner uses it since 2026-12-06, Forgejo, Garage
  and OpenBao since 2026-12-07. Left: Patroni.
- `src/nix/test/faults.nix`: `fault_left`, `fault_stuck` and the error of
  `fault_freeze` each build the same line of a pid and its `/proc` fields.

### Magic values

What is left goes in the fourth pass, since each fix changes a script, a config
that a test builds, or the CLI (decided 2026-12-05).

- **Ports without an option.** The ports that third-party software takes by
  default, because the module does not set them, are registered in
  `toh.meta.ports` but are no options: the ones of Ceph (the monitors, the
  dashboard and the range of the daemons), Samba, sshd, Chrony and CoreDNS. The
  helper servers of the tests (`src/nix/test/servers/`) register nothing. An
  option that the module sets writes the port into the config of the software.
- **Waits of the tests.** The `timeout=` of about 150 waits in the test scripts
  are magic numbers. Put them in `self.lib.test`, named by what they wait for,
  like the first wait on a whole stack, a unit on one machine, or a check of
  what is already up, and let the value follow the name. The global timeout
  already comes from the budget of the tier.
- **Init scripts.** Attempts, delays and timeouts are flag defaults of the
  Nushell scripts, not options. They go with the retries of the shared Nushell
  library.
- `src/nix/services/sssd/default.nix`: `ldap_schema = "rfc2307bis"` assumes that
  the directory names the members of a group by their DN, which LLDAP does. That
  is a hidden dependency on the implementation of the directory. The capability
  could say which schema its implementation serves, and SSSD read it from there;
  it may not be fixable if every implementation needs its own SSSD settings. It
  goes with the contracts of the capabilities, since the CLI shows every option
  of a capability.

### Small bugs

What is left changes a script or the secrets of the tests, so it goes in the
fourth pass (decided 2026-12-05).

- `src/nix/implementations/patroni/init.nu`: one retry message says it waits
  `$max_attempts` seconds instead of `$retry_delay`.
- `src/nix/implementations/patroni/init.nix`: the superuser passwords go into
  `psql -c`, so they are on the command line, in the process list.
- `src/nix/implementations/patroni/users.nix` and `valkey/users.nix`: the
  cluster makes a `tls-leaf` per user, with the address of whichever machine
  evaluates it, and every machine makes its own leaf anyway. Nothing reads the
  cluster one, only the password next to it, so drop it.

### Style

- **`NOTE` comments in scripts.** The comments of the Nushell scripts and of the
  Python in test strings are part of what the tests build, so the audit of the
  second pass left them for the fourth. Three need words: `chronyd/test.nix`
  labels its stops "expected stop", "unexpected stop" and "failure" and says
  nothing more. The two of OpenBao got their words on 2026-12-07.
- **Mustache in Nushell.** `cli/toh/version.nu` and `patroni/init.nu` put values
  in quoted strings, not raw strings. `cli/backup.nu` and `cli/restore.nu` use
  double braces, which escape HTML, in the name of a command, so the template
  makes code; they go with the CLI.
- `src/nix/test/faults.nix`: about 500 lines of Python in Nix strings. As an
  asset with its values passed in as JSON, it can be read as Python, with `ruff`
  in the dev shell for the editor.

### Layout

From the human's read.

- **Anatomy.** What is left of the
  [anatomy](./design.md#anatomy-of-services-and-programs) changes the text of
  scripts, so it goes in the fourth pass: the scripts joined per part, as listed
  there.
- **Capabilities.** What is left of
  [capabilities and implementations](./design.md#capabilities-and-implementations):
  Chrony does not follow its capability yet, because it runs on every machine as
  a client and the `enable` of `time` only means serving, so today it sets that
  `enable` itself from its `serve`, and the tests of Chrony still turn on the
  service. In the fourth pass its client side becomes a service of its own (see
  the design, decided 2026-12-06), and the tests turn on `time`. The tags of the
  implementations have no options yet; an option of a service moves into its tag
  once a deployment has to tune it through the capability.
- **Contracts of `shell`, `actions`, `webchat`, `alerts-chat` and `leasing`.**
  The five capabilities of 2026-12-04 have only `enable` and `implementation`
  (and the apps of `leasing`), and no contract test of their own; the tests of
  OpenSSH, the runner, Element, the bridge and etcd still test them as services.
  The fourth pass writes the contracts, since new tests change none of the ones
  that exist, and moves the options that clients need, like the SSH port, into
  the capabilities.
- `src/nix/programs/cli/default.nix`: the scripts of the CLI read the
  capabilities of a machine in its `meta`, like `$machine.meta.ldap.url`, so the
  CLI folds `toh.capabilities` back into `meta` in its old shape. In the fourth
  pass, the scripts read them from a `capabilities` of their own. The machine
  view of the CLI also keeps entries that are `null` only by accident, because
  they used to fail inside a `tryEval` that turned the failure into `null`:
  `cluster`, which holds the machine again so that no walk of it ends (and the
  walk only ended by luck, in the order the evaluator met the names in);
  `alerts`, `chat`, `git` and `metrics`, whose `url` defaults to a value of
  their own capability; and `time`, whose read-only `servers` got a definition.
  The CLI sets them to `null` itself now, and the fourth pass drops them, and
  with them the `tryEval`. It also leaves out the capabilities of 2026-12-04
  (`shell`, `actions`, `webchat`, `alerts-chat` and `leasing`), so that the
  tests that build it stay the same; the fourth pass puts them back. It also
  leaves out `toh.meta.ports` and the `databases` of the kv capability of
  2026-12-05, for the same reason, and gives the backends the numbers of their
  ports (`selfLib.capabilities.proxy.backendsOf`), because the backends of
  2026-12-05 name them.
- **Names of the NixOS modules.** The modules of the flake are an attribute set,
  so the tests import them in the order of their names, and that is the order of
  lists like `environment.systemPackages`. So a module that moves keeps its name
  until the fourth pass, when the tests are built again anyway: `pki`, `pki-ca`
  and `pki-build-on-activation` become `programs-pki` and its parts then. A file
  that was folded into another keeps its module there under its old name, like
  `services-forgejo-config` in `forgejo/init.nix`; they become one module of the
  part then. The same goes for the module and the test of
  `matrix-alertmanager-receiver`, which are still named
  `services-alertmanager-matrix`.
- **Services of their own that still lean on their parent.** The Forgejo runner
  runs as the `forgejo` user, reads the database of Forgejo to find its own id,
  and needs `forgejo-config`, which `forgejo/init.nix` also orders before it.
  Alertmanager reads the options of `matrix-alertmanager-receiver` to point its
  receiver at it, and the bridge is on by default on Alertmanager machines. With
  capabilities, each should only use what the `git` and `alerts` capabilities
  offer. No test runs either of them on a machine without its parent yet.
- `src/nix/programs/pki/`: the anatomy of a program has no `ca.nix` and
  `build.nix`. `ca.nix` is the copy of the nixpkgs module (see the plan,
  parked), so it stays a file of its own. `build.nix` holds the script of the
  program, in Bash; in Nushell as `script.nu` it changes every test, so it moves
  in the fourth pass.
- `src/nix/programs/cli/`: the scripts of the CLI are in `toh/` and `nixos/`,
  one folder per part, because a part reads every `.nu` file of its folder. They
  become the one `script.nu` of the anatomy in the fourth pass, since joining
  them changes the text of the CLI. `backup.nix` stays a file of its own until
  step 10.
- `src/nix/lib/nushell.nix` and `src/nix/programs/cli/lib.nix`: two leftovers of
  the overlays keep the text of every script as it was. The CLI starts with an
  empty part, which only adds empty lines, and the rendered text of a part is
  named after the attribute of its package, which needs `attr` next to `name`.
  Both go in the fourth pass.
- **No overlays of our own.** ToH ships no packages, so it should have no
  overlays. What is left in `src/nix/overlays/` comes from haraspkgs instead:
  `flake-root` and `writeNushellApplication` are the same packages there, and
  `mustacheRenderer` goes into haraspkgs in its next release. Once that release
  is out, update haraspkgs, take all three from there, and drop
  `src/nix/overlays/`, the `tohPackages` namespace in `src/nix/namespace.nix`
  and the `meta-overlays` module that hands it to the machines; the machines
  then only get the overlay of haraspkgs itself, for `harasPackages`. It goes in
  the fourth pass, because dropping our `flake-root` rebuilds every test and a
  new haraspkgs may change its other helpers too. The `writeNushellApplication`
  of haraspkgs needs a way to put a library on the include path first, like the
  `includePath` of ours, which the scripts use to find `src/nu`.

## NixOS 26.11

- `src/nix/test/notify.nix`: the test driver of nixpkgs master drains the notify
  socket of a container itself. Once 26.11 has that driver, delete the file.
  Until then it is harmless there, because it only reads a socket that is
  already empty.
- `src/nix/test/faults.nix`: check that `fault_kill` and `fault_revive` still
  work. `fault_kill` drops the cached `get_systemd_process` of the driver, so a
  revive waits for the pid of the new init. On master, that property reads
  `_notify_ready` and `_notify_leader_pid`, which the drain thread sets and
  nothing clears, also not `start()`. A revive could then get the pid of the
  killed init at once, and every command after it would fail. If so, clear both
  fields in `fault_kill` as well.

## Step 10: CLI

- `src/nix/programs/cli/backup.nix`: the backup and restore commands are
  unfinished and have no test; their `NOTE` says to ignore them. They are
  commands of the CLI, so they moved into its folder and get written for real in
  step 10.2.

## Step 11: ACL

- `src/nix/meta/user.nix`: more than one user, with ACL.
- `src/nix/services/openssh/default.nix`: accept SSH only from the VPN.
- `src/nix/implementations/cephfs/default.nix`: ACL for mounts.
- `src/nix/implementations/cephfs/apps.nix`: every machine with a mount gets the
  CephFS admin keyring, so any app machine can read and change the whole
  filesystem. The filesystem contract runs on that today.

## Step 12: Workflow tests

- `src/nix/implementations/openbao/users.nix`: the timer of
  `openbao-fetch-token` starts `openbao-fetch-two-hour-token.service`, which
  does not exist, so the token is never fetched again after the first time.

- `src/nix/services/etcd/default.nix`: every member starts with
  `initialClusterState = "new"`, which etcd reads only while a member has no
  data yet. A machine added to a running cluster would then make a cluster of
  its own instead of joining; it needs `existing`, and the cluster has to add it
  as a member first. The test of adding a machine will show it.

## Step 2 leftovers

- `src/nix/test/contracts/time.nix`: the contract queries the servers with
  `chronyd -Q`, which is chrony again. Switch to a client that is not tied to an
  implementation, a plain NTP client. It is fine as chrony for now, and
  `pkgs.ntp` could not be used because its source is not in the store.
- CI now runs `dev test`, which has not run on a CI machine yet. The runner
  needs `/dev/fuse` and `/dev/net/tun` in `extra-sandbox-paths` and enough RAM
  for one test at a time, and it may be too slow. If a hosted runner cannot do
  it, CI goes back to `dev check` and `nix flake check`, and the tests run on
  the human's machine.
- `dev test` runs one test at a time in CI. A CI matrix with one job per test
  name would be faster, if the runners can take it.

## Step 3 leftovers

- `src/nix/implementations/synapse`: URL previews are off, because Synapse would
  fetch pages from the internet. Decide if they are wanted, and if so how.
- The chat contract logs in once per client and retries only the steps after the
  login, which fits the default login rate limits of Synapse. Raise them if more
  contracts or apps log in often.
- `src/nix/implementations/synapse/default.nix`: the proxy takes plain HTTP to
  the backend, like the other services, which breaks invariant 4 until the Envoy
  step. The replication listener of the main process is the same: Synapse only
  speaks plain HTTP there, so the workers reach it through the proxy. The plan
  for the whole stack is that every service thinks it talks plain HTTP, TCP or
  UDP, and only the proxies talk to each other across machines, so that only
  proxy ports have to be open and each machine is a bubble. The proxy has to
  enforce it before invariant 4 holds.
- `src/nix/implementations/synapse/default.nix`: the worker takes only the paths
  that any instance can serve. Inbound federation transactions
  (`/_matrix/federation/v1/send/`) should go to one process per remote server,
  and pagination (`/messages`) has to stay on one process per room, so both go
  to the main process for now. `/sync` goes to the workers round robin, though
  it is cheaper when a user stays on one worker. All three need the proxy to
  balance by source address, by room or by user.
- `src/nix/implementations/synapse/init.nix`: the `kv` app of Synapse has
  `prefix = "all"`, so it can read every key and channel of its database. Narrow
  it in the hardening pass.

## Step 4 leftovers

- `src/nix/implementations/prometheus/default.nix` and
  `src/nix/implementations/alertmanager/default.nix`: these hops are plain and
  go straight from machine to machine, not through the proxies: Prometheus
  collecting every target, Thanos Query reading the sidecars, Prometheus sending
  to Alertmanager, and the copies of Alertmanager talking to each other. They
  break invariant 4 like the hops behind the proxy, and the same plan fixes
  them: only proxies talk across machines.
- `src/nix/services/matrix-alertmanager-receiver/default.nix`: the bridge logs
  in at every start, which leaves a new device on its chat user each time, and
  all bridges share that user, so many starts at once can hit the login rate
  limit of Synapse.
- `src/nix/implementations/synapse/apps.nu`: the `invite` of chat apps has no
  test.
- `src/nix/services/falco/default.nix`: take Falco from nixpkgs and drop the
  `nixpkgs-unstable` input once NixOS 26.11 is out.
- `src/nix/services/falco/default.nix`: nobody knows yet how noisy the stock
  rules are on NixOS. Look at the alerts of a real deployment and turn off or
  narrow the rules that fire for normal work.

## Parked: OpenBao fixes

- `src/nix/implementations/openbao/default.nix`: TLS for the HA cluster.

## Not placed yet

Service work that fits no step so far.

- **Alerts by email.** Alertmanager can send alerts by email through any SMTP
  server. It could be an app of the `email` capability, like Authelia, and send
  through Maddy, so alerts still arrive when the chat is down. Asked for on
  2026-12-06.

- `src/nix/meta/cluster.nix`: `toh.meta.cluster.machines` uses `types.raw`. It
  should use the real NixOS configuration type. Step 9 leaves `meta` as it is.

- `src/nix/meta/ports.nix`: `at` is half used. The backends find the numbers of
  their ports in `register` through `selfLib.registers.numberOf`, not in `at`,
  because `at` also holds the proxy ports of Envoy, which need those numbers, so
  reading `at` loops. Untangle it in a refactor of its own, decided 2026-12-05.

- `src/nix/implementations/samba/default.nix`: every Samba machine makes its own
  server identity (the SID in `secrets.tdb`), since Samba's databases are local.
  Files on CephFS belong to Unix users, so nothing should break, but a Windows
  client may show other owners after a failover. A Windows VM in the tests would
  need a downloaded image and a license, so check it with Samba's own tools
  instead: `net getlocalsid` on every Samba machine, and the owner of a file
  through `smbcacls` from the client before and after a failover. Pin the SID
  from the config if they differ, and try a real Windows client once by hand.
- **A killed container sometimes never stops.** Its init stays a zombie that
  systemd-nspawn does not collect. The kill now fails after `shutdownTimeout`
  and names the parents, but why nspawn hangs is not known yet. It happened in
  two of the four Samba runs that got to the second kill, and in no other test.
- **A dead first nameserver slows every lookup.** The glibc resolver tries the
  nameservers of a machine in order and waits its full timeout on a dead one, so
  a machine whose first CoreDNS is down resolves slowly until it comes back.
  Shorter `options timeout` or a local resolver would fix it.

- **Intranets (needs more thinking).** ToH should also run in an intranet, where
  only a little traffic goes in and out. A few relay machines would reach the
  outside for what cannot be done fully inside, like time, and the other
  machines would get it from them. Nothing is designed yet. Things to work out:
  which relays, what else besides time they serve, and what ToH itself reaches
  on the outside today (the public time servers in `chronyd`, and the public
  STUN servers EasyTier uses when `stunServers` is unset).
- **Public ingress (needs more thinking).** The other side of intranets: letting
  the internet in. Today every service is reachable only from the VPN. To
  federate the chat with the outside, or to open git or email to people outside,
  some machines take connections from the internet, under a public domain, with
  certificates from a public CA. It touches the proxy, DNS and the certificates
  of the whole stack.
- **Alerts that leave the cluster (needs more thinking).** Alerts reach the
  phone through a Matrix room on the cluster's own Synapse. When Synapse or the
  whole cluster is down, the alert about it cannot get out, and silence looks
  like all is well. Something outside the cluster has to notice the silence, for
  example a heartbeat alert that always fires and a watcher outside that
  complains when it stops. It is the same question as intranets and public
  ingress: what goes out of the network and what comes in.
- **Tuwunel instead of Synapse (spike).** Tuwunel is a Matrix server in Rust
  that needs far less memory than Synapse and has no workers, but it keeps its
  data in an embedded RocksDB and cannot use Postgres. It would run like Samba:
  one process behind an etcd lease, with its database on CephFS. Try it as a
  second implementation of the chat contract, and measure RocksDB on the CephFS
  kernel client of real machines (the containers use `ceph-fuse`, which says
  little about speed). Kept Synapse on 2026-11-20, because RocksDB on CephFS may
  be slow and hard to get right.
- `src/nix/meta/filesystem.nix`: more than one file system instance.
- `src/nix/implementations/cephfs/default.nix`: real disks for the OSDs.
- `src/nix/implementations/cephfs/default.nix`: more than one file system
  instance.
- `src/nix/implementations/chronyd/default.nix`: turn on NTS after the first
  sync.
- `src/nix/services/node-exporter/default.nix`: there is no alert for a clock
  that drifts. Chrony keeps the clock, and the faults of step 8.1 leave clock
  skew to monitoring, so a machine whose clock runs off should be an alert, for
  example from the timex collector of the node exporter.
- `src/nix/implementations/coredns/default.nix`: DNSSEC and DNS over TLS.
- `src/nix/implementations/coredns/default.nix`: the node domain is served by
  the hosts plugin with `fallthrough` and nothing after it, so a name it does
  not have gets a server failure and not an answer that the name does not exist.
  The DNS test helper had the same problem and serves zone files now. Synapse
  looking for SRV records failed on it.
- `src/nix/implementations/synapse/apps.nu`: every run logs in twice for every
  chat app, and the bridges of the apps log in too, all through the login rate
  limit of Synapse per address (`rc_login.address`, a burst of 5 and then one
  login in about five minutes). With three apps, the first run already gets
  refused and restarts until the limit lets it through, which takes many
  minutes. Found when `services-alertmanager-matrix` got a second app, and the
  test lifts the limit for now. Ways out: log in once per app and run, get
  tokens through the admin API instead of logging in, or raise the limit for the
  addresses of the cluster.
- `src/nix/implementations/forgejo/init.nu`: SSH keys of users could come from
  LLDAP, through a custom claim of Authelia (an `sshpubkey` claim behind a scope
  of its own) and `--attribute-ssh-public-key` of the OAuth source of Forgejo.
  The source asked for a `forgejo` scope for this with no Authelia side, which
  Authelia refuses, so both were dropped on 2026-11-28. It ties in with which
  people are static (see the open questions of the design).
- `src/nix/implementations/cephfs/apps.nu`: since 2026-11-29, the mount watch
  forces off, when it stops, every mount that does not answer within
  `mountWatch.stopTimeout`, so the last machine of a cluster, which has no
  quorum, can shut down; a ceph-fuse that still runs after `fuseExitTimeout` is
  killed. The container tests show it only for FUSE. What it does to the kernel
  client needs a VM test.
- `src/nix/implementations/forgejo/init.nix`: Forgejo (15.0.11) sends no PKCE
  challenge when a user logs in through Authelia, though Forgejo has sent one
  for OpenID Connect sources since 8.0 and the Forgejo guide of Authelia uses
  `require_pkce`. So PKCE is off for its client since 2026-11-28. Find out why
  (a setting of the source, a bug, a change in Forgejo), then turn it back on.
- `src/nix/services/forgejo-runner/default.nix`: the runners fetch the actions
  of `uses:` steps from `https://data.forgejo.org`, the default of Forgejo,
  which is on the internet. Point `DEFAULT_ACTIONS_URL` at the Forgejo of the
  cluster and keep the actions there.
- `src/nix/implementations/synapse/default.nix`: outgoing federation goes from
  the machine straight to the other server and not through the proxy, unlike the
  plan where only proxies talk across machines.
- `src/nix/implementations/envoy/default.nix`: proxy to the other proxies over
  TLS when the service is not on this machine, and to localhost when it is.
  Weight the backends by locality: this machine first, then the rack, the
  datacenter, the region and other regions. Envoy has locality-weighted load
  balancing built in.
- `src/nix/meta/time.nix`: Envoy can proxy UDP, which HAProxy could not, so once
  Envoy carries UDP, check whether time can use `toh.meta.backends` and the
  proxy and drop its own meta.
- `src/nix/implementations/coredns/default.nix`: sort the hosts of a service by
  locality (machine, rack, datacenter, region, other regions) and set a low TTL,
  so caches do not keep a stale order when something goes down.
- `src/nix/implementations/authelia/default.nix`: get time from an NTP server
  behind the proxy. The comment names Traefik for proxying UDP, which is stale
  now that the proxy is going to be Envoy.
- `src/nix/implementations/lldap/default.nix`: send app emails through the email
  capability (`toh.capabilities.email`).
- `src/nix/implementations/patroni/default.nix`: make the configuration store
  (etcd) configurable.
- `src/nix/programs/pki/default.nix`: use hex once cryl supports it. That is a
  cryl issue first.
- Once everything goes through the proxies: harden and tune the stack for the
  topology of a deployment on its own, and rewrite the load balancing rules from
  latencies measured while it runs. Only an idea so far.
