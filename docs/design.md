# Design

This page says what Tower Of HA is meant to be, how it works today, and where it
is going. The [plan](./plan.md) says how we get there, step by step.

Every statement here is one of three kinds:

- **Decided**: agreed on, change it only on purpose.
- **Proposed**: my suggestion, waiting for a yes or no.
- **Open**: a question that has to be answered before the step that needs it.

## What Tower Of HA is

Tower Of HA (ToH) is a set of NixOS modules that turn a few cheap machines into
one highly available service stack: VPN, DNS, proxy, database, key-value store,
S3, LDAP, single sign-on, email, git, files, secrets and, later, chat and
observability. It is free software from top to bottom.

The target hardware is a handful of Raspberry Pis. That is the yardstick for
memory, CPU and disk.

**Decided** on 2026-11-28. In the end, ToH takes three inputs and gives one
output:

- **People**: the users of the cluster, from the admins to everyone else.
- **Hardware**: the machines and what they offer.
- **The external**: what lives outside the cluster, like the DNS records that
  ddns-updater keeps, unless the cluster is an intranet.

The output is the NixOS configuration that the modules make from them.

## Scope

**Decided.** ToH protects data from leaking **through the network**. The two
main defenses are the VPN and TLS on every connection, even inside the VPN.
Machines and admins that are part of the cluster get a base amount of trust.

**Decided.** Leaking data from a **physical device** (a stolen disk, a lost Pi)
is out of scope. ToH is only the highly available service stack. Disks and other
physical concerns belong to whatever the machines run on.

**Decided.** Access control (ACL) means: which machines, users and services can
reach which other machines, users and services, no matter how they try (our CLI,
a service, or someone running `curl`). It should be as good as is reasonable,
not perfect. There are three levers, one per level:

- **EasyTier** for the network: who can reach which machine and port.
- **Envoy** for ports and applications: who can reach which service.
- **OpenBao** for secrets: who can read which secret.

## Invariants

These hold for every change. **Decided** on 2026-11-17. Where today's code
breaks one, the [plan](./plan.md#where-it-stands) says so.

1. **Free software only.** No unfree package anywhere in the closure of a
   machine, a test or the CLI.
2. **Sops is the source of truth for secrets.** The sops files in the repository
   of each deployment hold every secret. Everything else (OpenBao, files on a
   machine) is a copy made from them. Nothing writes back.
3. **Least privilege for secrets.** The sops file of a machine holds only the
   secrets that machine uses.
4. **TLS on every hop.** Every connection between two processes is TLS, also
   inside the VPN and also behind the proxy.
5. **High availability, no exceptions.** Every service runs on more than one
   machine. A service that allows only one active process at a time (like
   Synapse) gets failover through an etcd lease, and keeps its data in Patroni
   or Ceph.
6. **Tests test the real thing.** Tests use the same NixOS modules as a real
   deployment. Nothing that a machine needs to work is defined only in tests.
7. **Containers first.** Tests run as systemd-nspawn containers. A test runs as
   a VM only when containers cannot do it, and says why.
8. **Contracts, not implementations.** Each capability (VPN, DNS, proxy,
   database, ...) has tests that any implementation must pass.
9. **Cheap hardware.** A three-Pi cluster runs the default stack.
10. **No magic values.** Ports, timeouts and similar values are module options
    with defaults, as the coding style asks.

## Decisions

Made on 2026-11-16, when this plan was started.

- **Order of work.** Modernize first, then move the tests to containers and make
  them independent of the services, then add chat and observability, then swap
  out Nebula and HAProxy, then harden, then the CLI, ACL and workflows. Details
  are in the [plan](./plan.md#order).
- **haraspkgs is the base.** The flake, dev shell, overlays, tests and generated
  files all come from [haraspkgs](https://github.com/haras-unicorn/haraspkgs),
  as in the other repositories.
- **EasyTier is the VPN.** Nebula goes away. EasyTier has a broader community,
  better ACL and features, and is easier to set up on devices that do not run
  NixOS, which matters for friends who join.
- **Envoy replaces HAProxy.** HAProxy has an enterprise edition, so it is not
  fully free software.
- **Cryl manages secrets.** [cryl](https://github.com/haras-unicorn/cryl) should
  be enough for all secret needs. Where it is not, the change goes into cryl and
  is not worked around here.
- **OpenBao only distributes.** It is a server that other devices pull secrets
  from. It is never the source of truth.
- **The Synapse work restarts in step 3.** The `matrix` branch stays as a
  reference. Synapse allows only one main process per homeserver, so it gets
  failover through an etcd lease. Its data lives in Patroni and Ceph.

Made on 2026-11-17, after review.

- **ToH is a suite of NixOS modules.** That is the main way to use it, because
  NixOS modules are the most stable contract we can offer.
  `nixosModules.default` imports all of them, as haraspkgs does. Anything on
  top, like a flake wrapper, is an extra.
- **cryl renews only on request.** It regenerates a secret only when that secret
  has `renew = true`. That is enough for re-runs, and cryl needs no change for
  it.
- **The age key lives on the machine.** It is put there before the first boot,
  with guestfish or a similar tool. The fetch over the local network stays.
  Changed on 2026-12-12: `toh install` writes it with `debugfs` of e2fsprogs,
  because guestfish brings qemu and a whole appliance with it, see the CLI.
- **OpenBao serves the CLI** and holds the per-secret access rules (see
  [Scope](#scope)). Its current problems get fixed later, not in step 1.
- **One big pull request, no CI for now.** ToH is not meant to be used yet, so
  most steps land in one major pull request, and CI stays off until it is worth
  having.
- **`TODO` comments go into [todo.md](./todo.md)** for now, since most of them
  will be fixed in that pull request.

Made on 2026-11-19, while writing the contracts.

- **The Synapse workers run on every machine.** The main process holds the etcd
  lease and fails over, and the workers run on every machine, so a lost machine
  only loses its share of the work. Some worker roles allow only one instance,
  like the one that runs the background tasks. The Synapse chunk decides for
  each of them whether it takes the lease with the main process or is sharded
  across machines.

Made on 2026-11-20, while writing Synapse.

- **Singleton worker roles stay on the main process.** Background tasks, the
  federation sender and the pushers run in the main process, so they move with
  the lease. Sharding them across machines is for much later.
- **Synapse comes in two parts.** First the main process on the lease, behind
  the proxy. Then the workers on every machine, which need path routing in the
  proxy (a worker serves only some URL paths). Path routing goes into the proxy
  meta, HAProxy and the proxy contract in one go, so Envoy has the same
  requirement and ToH does not depend on HAProxy.
- **Path routing is a `route` on the HTTP endpoint that serves the paths.** Only
  the `http` and `https` endpoints have the option, since no other protocol has
  paths. A service with a `route` has no proxy address of its own and answers
  some paths of the address of the service it names. A path is a `prefix` or a
  `regex`, and a regex has to match the whole path, in the subset that RE2
  accepts, so that HAProxy and Envoy mean the same thing. The routes of an
  address are tried from the lowest `priority` to the highest, the first match
  wins, and the service name only breaks a tie. The proxy module writes its
  configuration in that order and does not pass priorities on, because every
  proxy tries rules in the order they are written. Envoy passes the same
  contract in step 6.
- **One worker per machine, and workers call the main process through the
  proxy.** Synapse is not active-active: the main process persists events, keeps
  the media and runs the background tasks, so only one runs at a time, behind
  the lease. What scales out are the workers, which answer sync and read
  requests and inbound federation, and they run on every machine. One generic
  worker process per machine is enough, because every worker is a full Python
  process and the target is a Raspberry Pi. There is no media worker: several
  media workers have to share one server and one of them runs the background
  jobs, so the main process keeps the media. Workers need Redis, which is Valkey
  through the `kv` capability. The replication listener of the main process
  speaks only plain HTTP, so it is its own proxied service,
  `synapse-replication`, and the workers reach it at the proxy address. It is a
  TCP service with TLS termination and not an HTTP one, because the workers send
  the name of the main process as the host header, which routing by host cannot
  use. That also means they never need to know which machine holds the lease.
  The hop from the proxy to the main process is plain until the proxy enforces
  TLS (see [todo.md](./todo.md)).
- **The `chat` contract.** An app that registers in `toh.meta.chat.apps` gets a
  chat user and a room, and its machine gets the password and the alias of the
  room in `toh.meta.chat.users`. The client logs in through the proxy, writes a
  message to the room, and a second client logs in on its own and reads it.
- **What survives a failover.** Synapse keeps its state in Patroni and on
  CephFS. The signing key of the server is made from a cluster secret and not by
  Synapse, because every machine must sign the same way, and the media store is
  a CephFS mount. The database is made with the `C` locale, which Synapse needs;
  `toh.meta.database.apps.<name>.dbLocale` asks for it.
- **Element is static files on every machine.** Element is a web app with no
  server of its own, so every machine serves it with `static-web-server`, behind
  its own proxy address and apart from the chat, as Element advises. Its config
  points at the chat and turns off what its sample config points at matrix.org
  and the services of Element.
- **The chat is ready to federate, but nothing outside can reach it yet.** The
  server name is `toh.meta.chat.serverName`, the part after the colon in every
  name, which cannot change once the server has users; it defaults to the proxy
  host. Synapse serves the server well-known file, so other servers find it at
  the proxy on 443 and not on 8448. It asks every server for its own keys and no
  third server, where Synapse would ask matrix.org. It refuses private addresses
  unless they are allowed, so it cannot be made to reach into its own network.
  Outgoing federation goes from the machine of the process straight to the other
  server, not through the proxy. Federating with the internet needs public
  ingress (see [todo.md](./todo.md)); until then it works with servers that can
  reach the proxies, which the federation test shows with a plain Synapse
  outside the cluster.

Made on 2026-11-21, while picking the observability stack.

- **Free software, and where possible free software of a non-profit.** Invariant
  1 is the floor: everything is free software. On top of that, ToH strives for
  software that is built by a non-profit and has no paid edition, like the
  projects of the CNCF. That is why Envoy replaced HAProxy. A component that
  meets only the floor is a known exception, with its reason here:
  - **Synapse:** Element sells Synapse Pro. Synapse is the only Matrix server
    that can run highly available, because the others keep their data in RocksDB
    or SQLite, which cannot live on CephFS. It stays until a Matrix server is
    written to be highly available.
  - **EasyTier:** free software, but not run by a non-profit.
- **The observability stack** answers [open question 1](#open-questions). It
  serves three goals: security (notice suspicious access), performance (latency
  and throughput of every hop, for rewriting the load balancing later) and
  alerts for both, which reach a phone through the chat.
  - **Prometheus** runs on any number of machines, and each copy collects
    everything, so any copy that is up keeps the alerts going. A new copy starts
    without history, which is fine, because ToH does not need a long record.
    Every copy asks every target on its own, so that traffic grows with the
    number of copies. So a deployment runs Prometheus, Alertmanager and Synapse
    on a few sturdy machines, at least two so that the alerts survive losing
    one, and the other machines are only collected.
  - **Thanos Query** runs next to every copy and merges them into one view, so a
    gap in one copy is filled from another. It is the query address of the
    `metrics` capability.
  - **Alertmanager** runs on any number of machines, which talk to each other so
    that an alert is sent once. Every Prometheus sends to every Alertmanager,
    not through the proxy, because that is how Alertmanager deduplicates.
  - **matrix-alertmanager-receiver** posts the alerts into a room of the chat
    app `alerts`. It is the only part here that is not from a non-profit, a
    small GPL bridge with nothing else to pick from.
  - **Logs stay in journald** on each machine. Shipping them adds no alert by
    itself; suspicious access shows in the metrics instead, for example the
    answers Envoy counts by status code.
  - **Falco** watches system calls for things like a shell in a service or a
    read of a secret it should not touch. It runs on every machine, and each
    match of one of its rules counts in its metrics and so becomes an alert. Its
    package and module come from nixos-unstable until NixOS 26.11 has them.
  - **No dashboards for now.** Perses keeps its dashboards in a local store by
    default, so a dashboard made on one machine is missing on the others, and
    the query UI of Thanos is enough for a look at a graph.

Made on 2026-11-25, before the faults of step 8. They say what the fault tests
check. First correct, then fast.

- **High availability is failover and distribution.** When one machine goes
  down, the service still answers and still has the same data.
- **Every confirmed write survives a failover.** A write the service said yes to
  is still there on the machine that takes over. For Patroni that means
  synchronous replication. Asynchronous replication, which is faster but can
  lose the last writes, may come up again later.
- **Failover happens on its own.** The right outcome is that the service comes
  back with no one doing anything. How fast is a tunable per service with a
  shared default, which the fault tests wait for. Making it fast comes later.
- **On a network split, one side keeps working and the other stops.** The side
  with a majority of the machines goes on, and the side without one stops taking
  writes. Anything else is either not highly available or a split brain, where
  both sides take writes that cannot be merged.

Made on 2026-11-25, during the faults of step 8.

- **DNS names only the relays that answer, in a fixed order.** Some clients try
  only the first address of a name, so CoreDNS leaves out a relay whose Envoy is
  not ready, and a machine gets its own relay as `127.0.0.1`. The order is not
  shuffled, because the same question should get the same answer. When no relay
  answers, every relay is named, so a broken probe does not empty the zone. Once
  clients go through a local proxy this matters less, but it stays as hardening.
- **A Valkey machine asks the cluster who the primary is before it starts.** Its
  server follows the primary that the other sentinels agree on last (the highest
  config epoch). When no sentinel answers, it keeps the role it had, and only on
  its very first start does it follow the bootstrap primary. There is no static
  primary in the config, because a machine that comes back would otherwise pull
  the cluster back to a stale one. Since 2026-11-29 the view that its own
  sentinel saved counts too. After the whole cluster stopped, a machine that
  boots second may find only the stale one that booted first, which never saw
  the failover; without its own view it followed that one and dropped the newer
  data. The redis module of nixpkgs points that saved view back at the bootstrap
  primary before every start of the sentinel and keeps its epoch, so the view is
  read before that.
- **Valkey can lose its last seconds of writes.** This is the one exception to
  "every confirmed write survives a failover". Valkey answers before it
  replicates and has no synchronous mode; `WAIT` would need the apps to ask for
  it, and they are not ours. So the primary refuses writes once no replica
  acknowledged within `toh.services.valkey.replicaMaxLag` (2 seconds), which
  keeps the loss to about those seconds. The apps keep only what they can lose
  there: caches, sessions and worker messages, and the queue of Forgejo, which
  can lose a job like a webhook delivery. The kv contract waits longer than the
  lag after each write before it kills a server.
- **CephFS keeps Ceph's waits for now.** When the active metadata server dies
  with its monitor, the monitors wait `mds_beacon_mon_down_grace` (60 seconds)
  before they replace it, and the new one waits `mds_reconnect_timeout` (45
  seconds) for the clients it knew. Both are tunables of the CephFS module with
  Ceph's defaults, and the fault tests of CephFS and of what lives on it wait
  for them on top of the shared failover time. Shorter waits come with the speed
  work. Since 8.5 the happy path of these services has the short waits of the
  fault tests too, because the fault tests run its driver.

Made on 2026-11-26, during the faults of step 8.

- **Samba keeps its own databases on each machine.** Samba shares its tdb files
  (passwords, secrets, locks) between machines only through CTDB, which ToH does
  not run. On CephFS, the machine that took over after a kill found them in
  whatever state the dead one left, and every login then hung on a lock. So they
  stay local, and every Samba machine sets the passwords of the apps itself.
  Only the user shares and their files are on CephFS. One smbd still serves at a
  time behind the lease, because two would not know each other's file locks.
- **Samba writes to CephFS before it answers.** smbd confirms a write before it
  is on disk unless the client asks for a flush, and a kill then lost a file
  that the client had been told was written. `sync always` makes every write
  wait for CephFS, which is slower but keeps what was confirmed.
- **A machine that is cut off refuses DNS for the services.** CoreDNS names the
  relays whose proxy answers, as each machine sees them. A machine split off
  from the others sees only its own, so it sent every client that still reached
  it to itself, where nothing could take writes. Now a machine that reaches
  fewer than half of the relays refuses the queries of other machines for the
  service names, and their resolvers ask the next nameserver. Its own programs
  still get an answer. Naming the other relays instead was simpler, but refusing
  says what is true: this machine does not know.
- **A CephFS mount that was evicted is mounted again.** When a machine is cut
  off for longer than the metadata servers wait for its mounts, they evict it
  and block it, so it cannot write over what the others did meanwhile. That
  fencing stays. But a FUSE mount that was evicted fails on every access for
  good, even after the split heals. So every machine runs a watchdog that lists
  each mount on a timer. A mount that fails at once is mounted again, and what
  needs it is started again. A mount that only takes long, like while the
  metadata servers fail over, runs into the timeout and is left alone. The
  kernel mount gets `recover_session=clean`, which does the same by itself.
- **A machine uses only its own relay while it answers.** Before, a machine got
  its own relay first and the others after it, so a client fell through to
  another machine when its own relay refused for a moment. Clients keep their
  connections, and one to the relay of another machine hung for good when that
  machine froze, because its kernel still acknowledged and so nothing ever timed
  out. Envoy health checks the hops behind it, but nothing checks the hop from a
  client to a relay. So CoreDNS answers the programs of a machine with only
  `127.0.0.1` while the relay there answers, and with the other relays only
  while it does not. A client that connects while its own relay is down can
  still end up on another one.

Made on 2026-11-28, during the faults of step 8.

- **A deploy restarts one machine at a time and waits for redundancy.** Before
  it restarts the next machine, the cluster has to be able to lose any one
  machine again, which is what the `redundant` checks of the tests say. Waiting
  only until writes work is not enough: CephFS, for example, takes writes again
  well before its placement groups are clean. The deploy of step 10 waits the
  same way. Changed on 2026-12-12: the deploy of step 10 deploys one machine,
  and the deploy of the whole cluster, which waits this way, comes with the
  workflows of step 13.
- **Without a majority, the machines that are left refuse writes.** They may
  take a write or two before they notice, like Valkey within its replica lag.
  What they confirmed then still has to survive.
- **After the whole cluster stopped, a service may wait for its newest data.**
  When the machines boot again one at a time, a majority is not always enough.
  Patroni lets only its last leader, or the standby it named, take over, so the
  database waits until that machine is back. That is the price of never letting
  old data take over. Once every machine is back, writes work again.
- **A failure during recovery needs no fault of its own.** Every round of the
  kill fault already waits until the cluster is redundant, then kills the next
  machine. That machine has to keep what was written while the last one was
  down.
- **Valkey keeps an append-only file.** Without a majority the others cannot
  elect a new primary, so a primary that restarts stays the primary, and its
  replicas copy what it has. With only the snapshots of Valkey that was nothing,
  and they dropped every key. The file is synced every second, which stays
  within the seconds that Valkey may lose anyway.

## Architecture today

This is how the code on `main` works, as read on 2026-11-16.

### Flake

`flake.nix` uses flake-parts and import-tree, so every `.nix` file under `src/`
is a flake-parts module. The flake exports:

- `overlays`: the composed overlays.
- `packages` and `apps`: the `toh` CLI.
- `checks`: the NixOS tests, the nix-unit tests and the lint check.
- `lib`: meant to be a public library, but always empty, because no value sets
  the `_tohFlakeLib` marker it filters on.

It does **not** export NixOS modules or any way to build a real machine. The
modules can only be used inside the tests today.

### Namespaces

- `toh.lib`: helpers, merged into one attribute set and passed around as
  `tohLib`. It is defined at the flake level and again inside every NixOS
  machine and every test, and some helpers read the NixOS config of the machine
  they run on.
- `toh.overlays`: overlays with dependencies, sorted into a graph. The flake,
  every machine and every module can add overlays, so each machine can end up
  with its own `pkgs.tohPackages`.
- `toh.meta`: what a machine knows about itself and the cluster.
- `toh.services.<name>.enable`: turns a service on.

haraspkgs now does the first two (`self.lib`, `self.overlays`) in a more general
way. It grew out of the same ideas.

### Machines and the cluster view

Every machine sets `toh.meta.machine` (name, index), `toh.meta.network` (VPN
address, interface, subnet) and so on. `toh.meta.cluster.machines` holds every
machine of the cluster, including the full NixOS config of each one. Modules use
it to find the machines that run a service, through helpers like
`tohLib.serviceMachines "patroni"`.

In tests the cluster comes from the test nodes (`tohLib.cluster.fromTestNodes`).
There is no equivalent for a real deployment yet.

### Services and capabilities

A service module turns on the NixOS service and declares what it offers:

- `toh.meta.backends.<name>`: the endpoint (protocol, port) and health check.
- `toh.meta.proxies.<name>`: where clients reach it through the proxy. The
  `toh.meta.proxy` module works this out for every service, from
  `toh.meta.backends` and the ports in `toh.meta.proxy.ports`, and the machines
  that set `toh.meta.proxy.enable` become `toh.meta.relays`. A proxy module only
  turns that flag on and serves what meta says.
- Capability options such as `toh.meta.database`, `toh.meta.kv`, `toh.meta.s3`,
  `toh.meta.ldap`, `toh.meta.oidc`, `toh.meta.email`, `toh.meta.git`,
  `toh.meta.chat` and `toh.meta.filesystem`. A service that needs a database
  registers itself in `toh.meta.database.apps` and gets a user, a database and
  certificates, without knowing it is Patroni.

DNS (CoreDNS) answers every service name with the addresses of all proxy
machines.

### Readiness targets

Each capability has a systemd target, like `toh-database-online.target` or
`toh-kv-online.target`. The service that provides it binds the target to its
unit, and services that need it wait for the target. This keeps services from
knowing about each other.

The base definitions of these targets (what each one waits for) are in
`src/nix/cluster/targets/`, which every machine of a cluster has.

### Secrets today

- Each module uses the options of cryl directly. A deployment is one cryl run:
  `cryl.runSteps` hold what the machines share, like the CA, in the root of the
  run, and `cryl.machineSteps` what one machine has, like a TLS leaf, in its
  folder. A machine first brings the files it needs from the run with
  `selfLib.cryl.fromRun`, so its sops file only holds what it uses. A key of
  `runSteps` runs once however many machines give it, and they all have to give
  the same steps, which is why nothing machine specific goes into one. Steps
  that must come first, like the CA, use `lib.mkBefore` or `lib.mkOrder`.
- A deployment imports the NixOS module of cryl and sets `cryl.enable` on its
  machines; the tests get both from `src/nix/test/secrets.nix`.
- Each module sets the sops secrets it reads in `sops.secrets` of sops-nix, with
  a mode of `selfLib.sops.modes`; a secret that everyone may read, like a
  certificate, has the `public` one, and the checks of the tests leave it out.
  `src/nix/cluster/secrets/` brings sops-nix, has it install the secrets through
  systemd, and orders `toh-secrets-initialized.target` after it; the secret
  store orders the fetch and the shred of the age key around it.
- In tests, `src/nix/test/secrets.nix` adds the steps that make the age key and
  the sops file from the keys in `sops.secrets`, and the test module of cryl
  points sops-nix at the result.
- The age keys are post-quantum (ML-KEM), as cryl makes them. The CA of the
  cluster and the TLS leaves are `ec-p384` by default (`algorithms` of
  `src/nix/programs/pki/lib.nix`), because Envoy, which connects to nearly every
  service, cannot offer ML-DSA signatures as a client yet. A leaf asks for
  `postQuantum` next to its step when everything that connects to it can take
  it, and one that needs the classical algorithm for another reason says why in
  a comment, like Authelia's JWKS.
- OpenBao, when enabled, does more than distribute. On the first machine it:
  initializes itself, stores its own root token and recovery keys in its own
  key-value store, and creates a user for every machine. `toh secrets publish`
  copies the sops files into it. Machines fetch their age key from OpenBao at
  boot, or are meant to from an "offerer" on the local network, which does not
  exist in the code yet.

### Tests today

`pkgs.tohPackages.testers.runToHTest` wraps `runNixOSTest` with QEMU VMs of 8
GiB and 4 cores each, and test modules under `src/nix/test/` for clusters,
scripted commands, a fake network, DNS, NTP, S3, HTTP and so on. The VPN tests
were the first to be independent of the implementation, and the contract shape
below follows them.

## Target architecture

### haraspkgs as the base

**Decided**, details **proposed**.

- `flake.nix` calls `haraspkgs.lib.makeFlake` over `./src/nix`.
- `toh.lib` becomes `self.lib` (read through `selfLib`), `toh.overlays` becomes
  `self.overlays` with the `tohPackages` namespace, and our own overlay graph
  code and its tests go away. **Done** in step 1, with two differences:
  - The helpers that read the NixOS config of a machine are now plain functions
    that take that config, like
    `selfLib.cluster.serviceMachines config "patroni"`.
  - A NixOS option `toh.overlays` stays, because modules add CLI parts that
    depend on the machine config. It starts from the flake overlays and is
    composed with the graph helpers of haraspkgs. Changed on 2026-12-01:
    `toh.overlays` goes away, and what modules build from the config of a
    machine comes from NixOS options, see the
    [anatomy](#anatomy-of-services-and-programs). **Done** on 2026-12-02.
    Changed on 2026-12-08: ToH has no overlays of its own, because it ships no
    packages; the helpers it had (`flake-root`, `writeNushellApplication`,
    `mustacheRenderer`) come from haraspkgs, and the `tohPackages` namespace is
    gone.
- The NixOS modules become `self.nixosModules` with `flake = true`, so a
  deployment can import them. `nixosModules.default` imports all of them.
- Tests become `self.nixosTests` (containers). Unit tests become
  `self.unitTests`.
- The dev shell becomes a haraspkgs dev module, which generates `.gitignore`,
  `.gitattributes`, the workflows, `LICENSE.md` and `CODE_OF_CONDUCT.md`.
- Nushell scripts use `pkgs.harasPackages.writeNushellApplication` and get their
  values from `renderMustache`, as the Nix style asks.
- Option docs are generated into the mdbook with `mkOptionsDocs`.

haraspkgs container tests do not configure QEMU nodes. A test that has to stay a
VM needs another way. **Done** in step 2 without going around haraspkgs: every
test is a `self.nixosTests` entry made by `selfLib.test.makeNixosTest`, and
`toh.test.kind` puts all machines of a test, helper servers included, into
`containers` or `nodes`.

### What a deployment looks like

**Decided.** A deployment is a set of NixOS machines, usually in the user's own
flake. It has:

- **One shared module**, imported by every machine of the deployment. It imports
  `nixosModules.default` and sets the options that must be the same everywhere,
  like the domain.
- **One module per machine**, which sets what is specific to that machine and
  picks the services it runs.
- **The cluster view.** The user passes the configurations of all machines into
  `toh.meta.cluster.machines`, so each machine can see where every service runs.
  This is how it works today in the tests, and it stays.

A thin wrapper could later do the parts every ToH flake needs anyway, like
filling in the cluster view. That comes later and is an extra. The tests build
their clusters the same way a user would, so tests and real deployments cannot
drift apart (invariant 6).

### Anatomy of services and programs

**Decided** on 2026-12-01. The code follows it in later chunks. The services
moved into `src/nix/services/` on 2026-12-02; their files follow later. Changed
on 2026-12-04: the services that implement a capability moved on into
`src/nix/implementations/`, see
[capabilities and implementations](#capabilities-and-implementations).

The NixOS modules of ToH are implementations, services and programs, one folder
each, in `src/nix/implementations/<name>/`, `src/nix/services/<name>/` and
`src/nix/programs/<name>/`, and the capabilities that the implementations serve,
one file each in `src/nix/capabilities/` (see
[capabilities and implementations](#capabilities-and-implementations)). A folder
is laid out the same way as every other folder of its kind, so the name of a
file says what is in it.

**A service** runs processes on the machines of the cluster, and an
**implementation** is a service that serves a capability. Every file of their
folder has one of these names, which mean the same in every service:

- `lib.nix`: what `self.lib` knows about the service, like the paths of its
  secrets and the names of its superusers, and the submodule of its options.
- `default.nix`: the service itself. Its `toh.services.<name>` option, its user
  and group, all of its processes (the workers of Synapse are Synapse, as the
  daemons of Ceph are Ceph), its ports, its readiness target, what it declares
  in `toh.meta`, and the capabilities it uses as an app.
- `init.nix`: what sets the service up on top of its processes: the config files
  it renders from secrets before it starts, the setup of the cluster once it
  runs, and later its workflows.
- `users.nix`: its users and their secrets, privileged ones included, like the
  admins of LLDAP and Ceph or the root of OpenBao, and the commands of the CLI
  that act as them.
- `apps.nix`: what the apps of the capability it provides get, like a database
  user, a bucket, a mount or a lease.
- `contract.nix`: how it plugs into the contract test of its capability, and the
  contract tests it makes with it.
- `test.nix`: its own tests.

A part gets a file of its own when it has options or a script of its own, and
not because `default.nix` gets long; otherwise it stays in `default.nix`. The
script of a part has its name, like `init.nu` for `init.nix` and `default.nu`
for `default.nix`, and a part that needs several commands puts them all into
that one script. A process that can run on machines without the service and only
uses its capability, like the Forgejo Actions runner or the bridge from
Alertmanager to the chat, is a service of its own, and since 2026-12-04 an
implementation of a capability of its own.

For the files of today that means:

- `forgejo/config.nix` and `synapse/config.nix` go into `init.nix`.
- `cephfs/admin.nix` and `lldap/admin.nix` go into `users.nix`, and so do
  `openbao/secrets.nix` and `openbao/token.nix`, which work for the root user.
- `cephfs/mounts.nix` and `etcd/lease.nix` become `apps.nix`.
- `synapse/worker.nix` goes into `default.nix`.

  **Done** on 2026-12-03 for the four above. A folded file keeps its NixOS
  module under its old name until the tests are built again (see
  [todo.md](./todo.md)).

- The scripts are joined per part, like `forgejo/auth.nu` and `actions.nu` into
  `init.nu`, and renamed, like `valkey/primary.nu` to `default.nu`. **Done** on
  2026-12-05 for the renames. The joins change the text of the scripts, so they
  wait for the fourth pass: `forgejo/auth.nu` and `actions.nu` into `init.nu`,
  and `openbao/secrets.nu` and `token.nu` into `users.nu`, both done on
  2026-12-07.
- `forgejo/runner.nix` and `alertmanager/matrix.nix` become services of their
  own. **Done** on 2026-12-03, as `forgejo-runner` and
  `matrix-alertmanager-receiver`, named after their programs like every other
  service. They still lean on Forgejo and Alertmanager until the capabilities
  (see [todo.md](./todo.md)).
- What plugs into a contract leaves `test.nix` for `contract.nix`. **Done** on
  2026-12-03. A machine that both files need, like the test server of Synapse,
  went into `lib.nix` as `testServer`.

**A program** is something a machine or a person runs that is no process of the
cluster, like the builder of the CA bundle (`pki`) and the CLI (`cli`). Some
programs, like `backup` and `status`, are commands of the CLI, which they add as
parts of it. Its folder has:

- `lib.nix`: what `self.lib` knows about the program and the submodule of its
  options, when it has any.
- `default.nix`: its `toh.programs.<name>` option and its package.
- `script.nu`: its script. A program has one; the CLI already joins its commands
  into one script.
- `test.nix`: its tests.

**Packages of the config come from options, not overlays.** An overlay suits a
general package, because a user can change every package through the config of
`pkgs`. What modules build from the config of a machine is no general package,
only scripts that make ToH work, like the CLI, the users commands that services
add to it, or `valkey-primary`. They came through the NixOS option
`toh.overlays`, which was hard to manage, and an overlay that depends on the
config of the machine leads the module system into infinite recursion. So
`toh.overlays` went away on 2026-12-02: a module builds such a package where it
uses it, with `self.lib.nushell.makeApplication`, and a service adds its part to
the CLI through `toh.programs.cli.parts`.

### Capabilities and implementations

**Decided** on 2026-12-02. The code follows it in later chunks. Changed the same
day: the options are `toh.capabilities`, plural like `toh.services` and
`toh.programs`, and the names inside `self.lib` are decided too, with
`self.lib.implementations` added.

**Done** in part on 2026-12-03. Every capability has its options in
`toh.capabilities`, every implementation is registered, and the contracts take
their tags from the registry. The helpers over the registry are in
`self.lib.implementing`, apart from it, so that no helper looks like an
implementation. Every implementation but Chrony follows its capability with
`self.lib.implementing.follow`. An implementation fills in its capability only
when the capability picks it (`self.lib.implementing.provides`), so Patroni on
its own is plain Patroni and no database capability. Since 2026-12-04 the tests
turn on capabilities and not services, and no capability module has config: the
proxy addresses are `self.lib.capabilities.proxy.addresses`, which Envoy sets
when it provides the proxy. What is left is in [todo.md](./todo.md).

**Decided** on 2026-12-04. A capability is something that other machines or
people connect to over a known interface, where a second implementation could
sit behind the same interface and the user of it would not care. The word is odd
for some of what it covers, and it stays. An implementation is a service that
serves a capability, so the services of `src/nix/implementations/` are the ones
that register themselves, and the services that serve nobody else, like
NetworkManager or SSSD, stay in `src/nix/services/`. A service that only adds a
target to a capability, like node-exporter, implements none. Five more
capabilities came from what had been plain services: `shell` (OpenSSH),
`actions` (the Forgejo runner), `webchat` (Element), `alerts-chat` (the bridge
from Alertmanager to the chat) and `leasing` (etcd), whose apps, the leases, are
in `toh.capabilities.leasing.apps` and no longer in `toh.leases`. The client
side of Chrony is no capability, only part of its implementation of `time`.

**Decided** on 2026-12-06: the client side of Chrony becomes a service of its
own in `src/nix/services/`, on every machine, which takes time from the machines
that serve it and none of them on a machine that serves. The implementation
follows `time` like every other one and adds the server part. Both set up the
one `services.chrony` of NixOS, each its own half. It changes the tests, so it
goes in the fourth pass. **Done** on 2026-12-08: the client is
`toh.services.chrony-client`, which a deployment turns on on every machine, and
`chronyd` follows `time`, turns the client on and only adds what serving needs.

A deployment turns on capabilities and picks who implements them, so an
implementation can be swapped without touching anything else. Each level sets
the one below it, as `services.<name>` in NixOS sets `systemd.services.<name>`:

```nix
# the shared module, the same on every machine
toh.capabilities.database.implementation = "patroni";

# the module of a machine that serves the database
toh.capabilities.database.enable = true;
```

- **`toh.capabilities.<capability>`** holds everything about a capability.
  `enable` is set per machine and says that the machine serves it; the cluster
  view finds the machines of a capability through it. `implementation` is the
  same on every machine and picks who serves it. Next to them are the options
  that any implementation needs, like the ports that clients connect to, and
  what is in `toh.meta.<capability>` today: the protocol, host and port, and the
  apps and instances.
- **`implementation`** is the name of an implementation, or an `attrTag` with
  its options, like `implementation.patroni = { connectTimeout = 10; }`. A name
  is the same as its tag with every option at its default, for deployments that
  do not tune it.
- **`toh.services.<name>`** and **`toh.programs.<name>`** hold the options of
  the implementation itself: `enable` and the same submodule that is its tag. A
  service looks at its capability first. When the capability is on and picks the
  service, the service turns itself on and sets its own options from the tag, as
  defaults, so a value set on the service directly wins. Then it sets NixOS from
  its own options. So Patroni also runs on its own, through
  `toh.services.patroni`, and a service that implements no capability, like
  journald, only has that option. A helper in `self.lib` does the first step, so
  no service writes it out.
- **An implementation is whole in its folder.** Its `lib.nix` holds what
  `self.lib` knows about it and registers it as an implementation. A capability
  builds its tags from the implementations that name it, so it lists no
  implementation. The contract tests take their tags from the same place,
  instead of each implementation adding one to `implementationModules`.
- **`self.lib` mirrors the options.** `self.lib.services.<name>`,
  `self.lib.programs.<name>` and `self.lib.capabilities.<capability>` hold the
  values and helpers of one service, program or capability, like the names of
  the superusers of Patroni in `self.lib.services.patroni`.
  `self.lib.implementations.<name>` holds what makes one an implementation: the
  capabilities it implements and the submodule of its options. A capability goes
  over `self.lib.implementations` and nothing else, so nothing is found by a
  naming convention. The helpers that belong to none of them, like
  `self.lib.systemd` or `self.lib.users`, stay at the top. The helpers for
  endpoints moved from `self.lib.services` to `self.lib.endpoints` to make room,
  and for the same reason `toh.meta.services` was renamed to
  `toh.meta.backends`, the name proxies use for what they forward to, next to
  `toh.meta.proxies`, where clients reach it.
- **A capability module only declares options.** It has no config. What one does
  today, like the proxy addresses in `meta/proxy.nix`, becomes a helper in
  `self.lib` that the implementations call.
- **One file per capability.** `src/nix/capabilities/<capability>.nix` holds its
  options and its own values in `self.lib.capabilities.<capability>`, like
  `selfLib.capabilities.database.protocols`. The rest of `meta`, like the
  machine, the network, the cluster and the secrets, stays in `src/nix/meta/`
  for now. How it splits is decided once the capabilities are out of it.
- **Ports.** A port that clients connect to is an option of the capability. A
  port that only the implementation uses is an option of the implementation.
- **Ports are registered.** **Decided** on 2026-12-05. A service registers every
  port it sets or opens in `toh.meta.ports.tcp.register` or
  `toh.meta.ports.udp.register`, from the port number to the name of what
  listens, like `"5432" = "patroni-postgres"`. The register is an `attrsOf str`,
  so when two names take one port on a machine, the machine does not evaluate,
  and the error names both files. The same name twice is fine. `at` is the
  register the other way round, from the name to the port, and fails the same
  way for a name on two ports; `self.lib.registers.inverse` makes it. An
  assertion reads it on every machine, because the module system only finds a
  clash when it merges the value. The option of the service stays the source of
  truth, and its module registers it, so a port that a deployment changes moves
  in the register too. Ports that the software takes by default and the module
  does not set are registered without an option. One exception: the TCP ports
  that Envoy takes for the services it proxies are in `at` and not in the
  register, because they come from the ports of the backends, which are found in
  the register of the machine that runs them, so a registered proxy port makes
  the evaluation loop. An assertion of Envoy stands in: no proxy port may be in
  the register or twice. Backends find their ports in the register with
  `self.lib.registers.numberOf` and not in `at`, because the module system reads
  every definition of `at` to list its names, and `at` holds the proxy ports.
- **Backends name their ports.** **Decided** on 2026-12-05. The port of an
  endpoint or a health check in `toh.meta.backends` is the name that the service
  registered, like `"patroni-postgres"`, and not a number. The proxy finds the
  number in the register of the machine that runs the backend, with
  `self.lib.capabilities.proxy.backends`, so a name that nothing registered
  stops the evaluation. The ports of `toh.meta.proxies` stay numbers, because
  the proxy makes them and everything else reads them.
- **KV databases are registered across the cluster.** **Decided** on 2026-12-05.
  The databases are shared by every machine, so a number is taken for the
  cluster and not for a machine. An app registers the database it takes in
  `toh.capabilities.kv.databases.register`, from the number to its name, on its
  own machine, and the implementation of the capability makes
  `toh.capabilities.kv.databases.at`, from the name to the number, out of the
  registers of all machines with `self.lib.registers.inverse`, so that a name
  with two numbers fails to evaluate. Two names on one number of two machines,
  which no register shows alone, fail an assertion of the implementation, made
  with `self.lib.registers.clashes`. The number of an app still comes from the
  port of its service. The `database` of an app in `toh.capabilities.kv.apps` is
  the name it registered, and the implementation finds the number in `at`, so a
  name that nothing registered stops the evaluation. Its `instances` hold the
  number, because the apps hand it to their software.

Later, one option turns all of it on: `toh.enable`, with `defaultCapabilities`
and `defaultImplementations`, both on by default, which turn on every capability
and pick the default implementation of each. That should be enough for most
deployments.

### Secrets flow

**Decided**: sops in the deployment repository is the source of truth, and cryl
makes and renews the secrets.

1. The deployment repository holds one sops file per machine. Shared secrets,
   like the CA, are copied into a machine's file only if that machine uses them.
2. The ToH CLI runs cryl. cryl only makes secrets that are missing and renews
   the ones marked `renew = true`.
3. cryl writes the sops files back into the repository. The admin reviews and
   commits them.
4. Each machine has its own age key on disk, put there before the first boot. It
   decrypts its sops file with that key through sops-nix.
5. OpenBao gets a copy of every sops file, the one of the cluster and the one of
   every machine, from `toh secrets publish`, which is the only thing that
   writes them (decided on 2026-12-22). Devices only read it. If OpenBao is
   lost, it is rebuilt from the sops files and nothing is gone. Who reads which
   secret is the ACL of step 12, and not a list of what gets copied.

**Decided** on 2026-12-11: what cryl needs again on its next run, like the age
key of every machine, the secrets of the cluster and the external ones, is in
sops in the repository too, so it survives between runs. One master age key
unlocks every sops file of the deployment. A person keeps it outside the
repository, somewhere reachable by another person they trust, and cryl reads the
secrets of the last run with it. That needs two changes in cryl, which come
before the workflows of step 13: a sops file for more than one age key (the
machine and the master), and importing the secrets of the last run from sops.
Until then, a run of cryl makes anew every secret its specification does not
import.

### OpenBao

**Decided**: OpenBao serves the CLI and holds the access rules per secret. It
never holds anything that is not also in a sops file (invariant 2), and it
serves over TLS (invariant 4). Today it breaks both, see the
[plan](./plan.md#security). That gets fixed later, not in step 1.

### Network and ACL

**Decided**: EasyTier carries all traffic between machines and devices, and the
ACL uses the three levers in [Scope](#scope).

**Proposed** for step 12: the rules are declared once, in the shared module, as
who may reach what (for example "group `admins` may reach `ssh` on every
machine", "service `forgejo` may reach capability `database`"). Modules turn
them into EasyTier rules, Envoy rules and OpenBao policies, and into nftables
rules on each machine where EasyTier cannot express them. The proxy is not the
only gate: a backend port is closed to everything except the machines that
should reach it.

### CLI

**Decided** on 2026-12-10, before step 10:

- **Everything the tower provisions can be reached and administered through the
  CLI.** That is the point of the CLI; everything else here makes it nicer to
  use.
- **One CLI for the whole cluster.** It is built from the deployment, so it
  knows every machine, and it runs anywhere on the VPN, on a machine of the
  cluster or on a device of an admin. It reaches the services through the
  proxies and the secrets through OpenBao. It reads which machine it runs on and
  as which user, so that the ACL of step 12 can decide what it offers on all
  three levers. Until then it acts as if it were root everywhere, but its
  commands are grouped so that the ACL can turn them on and off.
- **Commands per capability.** The commands belong to a capability, not to its
  implementation. An implementation adds only the helpers that a command of its
  capability cannot do without, as rarely as a test is a VM test. A service that
  implements no capability has commands of its own. The commands do not
  reimplement the CLIs of the software: they run a well-known client of the
  capability, like `usql` for `database` and Himalaya for `email`, with what the
  tower knows, which machine to reach and which secret to use. What such a
  client prints that is no data, like the rows of a query, goes out as text. A
  capability with commands is a folder, with them in its `cli.nu`, and an
  implementation hands them data through an option of the capability, like
  `toh.capabilities.kv.logins`, which names the secrets of each user, and code
  only where data is not enough. A command is there when an implementation
  provides its capability to the cluster; the ACL of step 12 narrows that to
  what the machine and its person can reach.
- **Every capability has commands** (decided on 2026-12-16). They reach the
  capability through the protocol it speaks, not through a tool of one of its
  implementations, unless the API of the software is the protocol, like the API
  of Alertmanager for `alerts` or of Forgejo for `actions`. A capability that
  people use gets a command that reaches and administers it as one of the users
  of its apps, picked with `--user` like every login, until the ACL of step 12
  has people of their own: git with the login, smbclient on a share, the client
  API of Matrix, amtool, a query of the metrics. A capability that serves
  machines and has nothing to administer, like time, the vpn, the proxy, DNS or
  leasing, gets a read-only command that asks every machine that serves it, like
  the time of each over NTP or a ping of each member of the vpn.
- **Nix declares what the cluster needs, the CLI adds the rest.** The users and
  everything else that the cluster cannot work without are declared in Nix and
  stay for good. A deployment adds everything else for its own purposes through
  the CLI, like people and their accounts.
- **Nushell data inside, a format at the edge.** Every function of the CLI takes
  and returns Nushell data. What `toh` prints is text made for the terminal by
  default, and JSON, YAML or TOML in their modes. A Nushell caller takes JSON
  and pipes it into `from json`.
- **Missing input through gum.** Every command takes all of its input as
  arguments, and asks for what is missing through gum, the same way for the same
  kind of input, like one picker of machines.
- **One action per command.** A command does one thing, like back up, restart or
  restore, and never a chain of them, though the one thing can take several
  steps, like fetching a key from OpenBao and running restic. It does not roll
  back when it fails, which is often impossible, so it does no more than its one
  thing. Its retries and timeouts are options, which environment variables
  override, like those of the scripts.
- **Three modes, independent of each other.** Each is an environment variable,
  which commands like `toh json ...` set before they run the script again with
  the rest of the arguments:
  - The output: text, JSON, YAML or TOML.
  - The changes: ask, yes or dry run. A destructive change asks first in the
    terminal, by having the person type the name of what it overwrites, like
    `forgejo` for a restore of that database, so that a quick yes does not lose
    the wrong thing; other changes do not ask, and `--yes` skips the question. A
    dry run reads all it needs and changes nothing, and its result is the list
    of changes it would make. Yes and dry run together make no sense, so they
    are one setting.
  - The interaction: terminal, or script for no prompts and no log file, the log
    lines on stderr, and a short, specific message when something fails.
- **Stdout holds only the result**, in the format of the output mode. Messages
  for the person go to stderr, and so do the log lines in script mode, so a
  script can pipe the result on.
- **Logs for the person and for debugging.** In the terminal the CLI says
  plainly what it does and what went wrong, and when a program it ran fails, it
  shows the last lines of its output, like Nix. One log file per run, under
  `$XDG_STATE_HOME/toh/`, holds everything: what the CLI said and the whole
  output of every program it ran, in logfmt, which reads well raw and turns into
  data with one parse. One internal function writes to both, with no log levels
  for now.
- **No terminal, no prompts.** Besides script mode, the CLI asks nothing when
  stdin or stderr is no terminal, so a forgotten argument fails in CI and does
  not hang. A destructive change there, or in script mode, fails without yes or
  dry run and says which of the two to pass.
- **Secrets through one function.** Every command gets its secrets through one
  internal function, from OpenBao, so the ACL of step 12 only has to change that
  function. It also tells the log what to hide: every secret is replaced by one
  fixed string, which does not give away its length. The function keeps every
  value it hands out for the rest of the run in the environment of the CLI, and
  every program the CLI runs goes through one helper that hides them from it. A
  program that prints a secret anyway, changed so the log cannot find it, gets
  replaced by another program. Secrets never go on a command line. A secret is
  named by its key in cryl. The tests read it from sops instead
  (`TOH_CLI_SECRET_SOURCE=sops`), from the secrets that sops installed on the
  machine that runs the command, so a test needs no OpenBao.
- **Logging in to OpenBao is a command of its own.** The device keeps what
  OpenBao gives it, and OpenBao manages the session. A token in the environment
  works too, which is how the tests log in. The token of a machine is not for
  the CLI: it fetches the age key of the machine and nothing else.
- **People log in to OpenBao with their LDAP account** (decided on 2026-12-11),
  through the LDAP method of OpenBao against LLDAP, so nobody has a second
  password. LLDAP already is where every login of the cluster comes from,
  through SSSD and Authelia, so OpenBao trusting it adds no new root of trust,
  only a connection, which stays narrow: LDAPS with the CA of the cluster
  verified, a read-only user to bind as, policies only for the members of one
  group of LLDAP, which only its admins change, and short-lived tokens. When
  LLDAP is down, the sops files still hold every secret. Authelia stays out: it
  checks passwords against the same LLDAP and only adds a browser; the second
  factor it could add is a question for the ACL of step 12. The group is the
  admin group of the directory (`lldap_admin` for LLDAP) by default (decided on
  2026-12-12): its members decide who is in every other group, so a group of its
  own would trust them all the same. The CLI reaches OpenBao over HTTPS through
  the proxy, and the proxy reaches OpenBao in plain HTTP until all traffic goes
  through Envoy.
- **The secret commands run cryl in the deployment repository** (decided on
  2026-12-11). The CLI has cryl in its path and hands it its specifications as
  JSON on stdin, which `nix eval --json` makes from the flake of the deployment.
  They run in a checkout of that repository, and not on the copy in the store,
  because cryl writes the sops files that the admin reviews and commits. Where
  they run later is a question for the workflows of step 13. The specifications,
  and whether cryl runs sandboxed and with which arguments, are the `cryl`
  output of the flake that cryl's flake module makes. ToH has no flake module of
  its own for now: the specifications of the cluster stay in the test module
  until the changes in cryl above are done, and a deployment wires its own until
  then.
- **`toh secrets publish` copies the sops files into OpenBao** (decided on
  2026-12-22). It runs in a checkout of the deployment, like the commands that
  run cryl, and decrypts the file of the cluster and of every machine with the
  master age key, at paths of the secrets capability, relative to the checkout.
  Each file replaces its folder in OpenBao, whose key-value store keeps the
  versions before, and the folders of machines that the cluster no longer has
  are deleted with every version. It is one change, which asks the person to
  type the hostname of the machine it runs on, so that it does not run by
  accident, and in the workflows it runs after a deployment, with yes. The key
  comes from a file named by `--master-key-path` or `TOH_CLI_MASTER_KEY_PATH`,
  or from `TOH_CLI_MASTER_KEY_VALUE`, and never from an argument, which every
  process of the machine can read. The command exists only in a cluster with the
  secrets capability.
- **Install and deploy go through NixOS itself** (decided on 2026-12-12), for
  one machine at a time, so deploy-rs is gone.
  - `toh install` builds `system.build.images.<variant>` of the machine, an SD
    card by default. The image is not compressed, because it is written straight
    to a disk. It copies the image out of the store and writes the age key of
    the machine into its root filesystem with `debugfs`, which needs no mount
    and no virtual machine, unlike guestfish.
  - `toh deploy` puts the age key on the machine first, so that it decrypts its
    secrets. Then it builds the system, signs it on the device of the admin with
    `nix store sign`, copies it with `nix copy` over SSH on the port of the
    shell, and switches to it with `nix-env --set` and
    `switch-to-configuration`.
  - **Every machine trusts one signing key of the cluster.** cryl makes it, and
    sops installs its public half in a file that `nix.conf` includes. So the
    user of the cluster needs no `trusted-users`, and the machines do not accept
    unsigned paths. Its private half is a cluster secret that only the CLI
    reads. Nix signs only with ed25519, see the to-do list.
  - **Root goes through sudo with a generated password.** With
    `toh.meta.user.generatedPassword`, cryl makes a password for the user of the
    cluster on every machine, and the user is in `wheel`. The CLI reads the
    password as a secret and hands it to `sudo -S` on stdin, with what the
    command reads after it. Some deployments may not want a user who can sudo
    with a password; that may be revisited.
- **`toh status` asks the machines and the alerts** (decided on 2026-12-12). For
  every machine it asks systemd over SSH for its state and its failed units,
  without sudo; a machine that does not answer shows as unreachable. It runs the
  health check of every backend in `toh.meta.backends` against each copy of the
  service, from the device it runs on, the way the proxy reads them, so it shows
  which copy is down; a check through the proxy would show only whether one copy
  answers. When the cluster has alerts, it lists the ones that fire, and when
  the alerts do not answer, it says so and shows the rest.
  - **The CLI has a certificate of its own** from the CA of the cluster, for the
    health checks that speak TLS and want one from the client, like the proxy
    shows them its own.
  - Once all traffic goes through Envoy, every copy of a service gets an address
    of its own on the proxy, and the checks can go there; until then, the ACL of
    step 12 has to let the device of an admin reach the health ports.
- **Backups are logical, per capability, in restic** (decided on 2026-12-14).
  Each capability exports and imports its data over its own interface, from the
  device of the admin, with what its implementation hands it as data, like the
  user that backs up and the databases to leave out. So a backup restores into
  any implementation of its capability, and nothing stops for it. Copies of the
  files of the services were dropped: a rolling backup takes each machine at
  another time, so the copies of a replicated service do not match, and the
  pieces of a sharded one, like Garage or CephFS, only restore all at once.
  - The backups go into one restic repository, outside the cluster. A backup is
    one or more snapshots, each tagged with its capability and with the id of
    the backup, the time it began, so that `toh backup` backs up every
    capability as one backup and `toh restore` restores one backup. Restic
    encrypts and deduplicates them, so a daily backup stays small.
  - **Nothing goes to disk on the way** (decided on 2026-12-14). A dump of a
    database streams into restic as a snapshot of its own; the buckets of S3 and
    the whole filesystem are mounted through FUSE, rclone and ceph-fuse, and
    restic reads them from there. A restore streams back the same way:
    `restic dump` into `pg_restore`, into `rclone rcat` per object, and
    `restic restore` into the mount of the filesystem. So the device of an admin
    needs FUSE, the setuid `fusermount3` of the system for a user that is not
    root, like `programs.fuse.enable` on NixOS. `restic mount` was dropped for
    it: it needs the `fusermount` of FUSE 2, which NixOS no longer has.
  - **The order is the database, the filesystem, then S3.** Garage has no
    snapshots, so its objects are copied while apps write; a backup that takes
    S3 last holds every object the database points to. Apps that point from one
    store into another have to live with what was deleted on the way, as they
    would anyway.
  - The filesystem is backed up from a snapshot of CephFS, a `.snap` folder that
    freezes every file at one moment, like a power cut would.
  - **A backup that opens:** right after it writes a backup, the CLI reads it
    again: every dump through `pg_restore`, every other file with `restic dump`.
  - **The password of the repository is a cryl secret of the cluster**, so
    backups can run without a person later. `toh backup init` tells the person
    to keep a copy where another person they trust can reach it. Restic encrypts
    every snapshot with one key of the repository, so a password per backup
    would need a repository per backup; handing out one backup alone is a later
    `restic copy` into a repository of its own, see the to-do list.
  - A restore replaces the data of one capability, or of all, and asks first. It
    does one database in one transaction, so one that fails leaves it as it was,
    and deletes the objects and files that came after the backup. What Nix
    declares, like the users of the database and the buckets, is no part of a
    backup. The key-value store has no backups: Valkey keeps nothing on disk,
    and what it holds, like sessions and caches, may be lost.
  - Until the ACL of step 12, the CLI backs up as the admins of the
    implementations: `postgres`, the `admin` of Garage, which may read and write
    every bucket, and the `admin` of Ceph.
- **What Nix declares stays out of reach.** People manage what they add
  themselves, like their own Postgres users or Samba shares, through the CLI.
  What Nix declares changes through the flake of the deployment, so the CLI
  changes and deletes none of it, and says so.
- **Never as root.** The CLI fails when it runs as root. The tests run as root,
  so they set `TOH_CLI_ROOT=true`, which allows it and which only they use.

**Open**, for the last chunk of step 10, which also decides whether they are
built in step 10 or go to the to-do list:

1. **Interactive commands**, like a shell on a machine or a session of `usql`.
   **Decided** on 2026-12-14, as proposed: the CLI runs the program itself with
   the terminal handed over (`toh-cli external interact`), gives it the secrets
   through its environment or a file in `$XDG_RUNTIME_DIR`, and removes the file
   when the program ends. Nothing the program prints is captured or logged, and
   without a terminal it fails and says to pass a command. A command that runs a
   client opens a session of it when it gets no arguments: `toh shell`,
   `toh database` and `toh kv`. Himalaya and s3cmd have no session of their own,
   so `toh email` and `toh s3` still need a command.
2. **How text looks.** How tables and records show in the terminal, and whether
   gum has helpers for it. To look at it without a cluster, `dev preview` runs
   the real CLI of the repository against a fake one. Every command of the core
   that reaches outside is `toh-cli external <command>`, with a fixed id of its
   call site first and a subject, and reaches the system only through
   `system.nu`, which the preview swaps for a fake that answers each call by its
   id and subject from the `preview.toml` next to the `cli.nu` of its part, or
   from `src/nix/programs/cli/preview/answers.toml` for the core, with a
   scenario over it. So the results are the real ones of fake answers, and
   `dev check` makes sure every call site has an answer. **Decided** on
   2026-12-15, by looking at it: an opaque record cannot look good, so a command
   shows what it finds with `toh-cli output "<tag>" --subject <x> $record`, as
   soon as it has it, with a fixed tag like the id of a call site. In the text
   mode, one mustache template per tag, `<tag>.mustache` next to the `cli.nu` of
   its part, makes Markdown of the record, which glow shows in a terminal and
   which goes as it is into a pipe. JSON shows one line per output, YAML one
   document and TOML one entry of `output`, each with its tag, subject and
   record, so a script reads them as they come. `dev check` makes sure every tag
   has one template and every template a tag. An output that says what a change
   did is in the closure of the change, and a dry run shows each change it skips
   as the output `dry-run` instead. A step that runs the CLI again, like a
   capability in `toh backup`, shows the outputs of that run as its own. A
   command that passes a program through, like `toh kv`, shows what the program
   printed in a code block, and a pipe gets it as it is. In a terminal, the
   steps of a command show in a spinner on the last line, which a background job
   draws. On the way: Ctrl+C ends the whole CLI with 130, because every catch of
   the CLI raises it again, and no command has a required positional, because
   Nushell refuses one without them even for `--help`; what is missing is picked
   or asked for with gum.

### Capabilities and contracts

**Decided** as step 2. Each capability gets a test module, in the shape of the
VPN tests: it takes the implementation as a parameter and checks the behavior
any implementation must have. The `toh.meta` options for a capability say
nothing about the implementation. The proxy addresses moved out of the HAProxy
module into `toh.meta.proxy` on 2026-11-18, so Envoy can serve the same ones.

**Decided** on 2026-11-19: the shape of a contract.

- **One test module per capability**, `src/nix/test/contracts/<capability>.nix`,
  with its options under `toh.test.contracts.<capability>`.
- **The implementation is a tag.** `implementation` is an `attrTag`, so a test
  picks one implementation and could pass it options. The tags come from an
  internal option, `implementationModules`, an `attrsOf deferredModule` with one
  submodule of options per implementation. The contract does not know any
  implementation. Changed on 2026-12-02: the tags come from `self.lib`, as for
  the [capabilities](#capabilities-and-implementations).
- **An implementation plugs itself in** with a test module next to its service,
  in its `test.nix` (in its `contract.nix` since the
  [anatomy](#anatomy-of-services-and-programs) of 2026-12-01). That module adds
  its tag to `implementationModules`, and when a test picks that tag, sets up
  the servers: its own service and whatever it depends on. For now every
  implementation submodule is empty, because every option there would need its
  own tests.
- **A separate client** checks the capability. It runs nothing of the
  implementation and knows only `toh.meta.*`: it registers an app, gets its
  connection details back, connects and uses the capability. It does not wait on
  readiness targets or units, only on the connection working. Names resolve
  through the DNS helper server of the tests, so the client does not depend on
  the DNS implementation either. The DNS contract is the exception: it turns the
  helper off, so the client asks the implementation. Two contracts bend the rest
  of this on purpose. The time client is no ToH machine: it asks the servers of
  `toh.meta.time.servers` over plain NTP. The secrets client uses the token its
  machine fetched, because the `bao` CLI needs one; that contract is that the
  CLI works, which only Vault and OpenBao offer, so it is tied to how OpenBao
  lays out its secrets.
- **Happy path first.** A contract checks that the capability works. Losing a
  machine and other unhappy paths come in later contracts, and the nasty faults
  in [step 8](./plan.md#step-8-chaos-engineering).
- **Implementation tests stay** for what only that implementation has, like
  `patronictl list`. A contract chunk drops the service tests that its contract
  now covers.

With Patroni, the database contract looks like this:

```nix
# src/nix/implementations/patroni/contract.nix
self.lib.test.testModules.contracts-database-patroni =
  selfLib.test.contract.implementation {
    capability = "database";
    implementation = "patroni";
    server = {
      toh.services.etcd.enable = true;
      toh.services.coredns.enable = true;
      toh.services.envoy.enable = true;
      toh.services.patroni.enable = true;
    };
  };

self.lib.test.faultTests.contracts-database-patroni = {
  toh.test.contracts.database = {
    enable = true;
    implementation.patroni = { };
  };
};
```

`faultTests` (`src/nix/test/faults/default.nix`) makes the happy path and one
test per fault from it: `contracts-database-patroni`,
`contracts-database-patroni-kill`, `-split` and so on. The tests per fault
evaluate no machines of their own: they run the driver of the happy path, with
their fault in the environment variable `TOH_FAULT_KINDS` and their own global
timeout, `toh.test.faults.globalTimeout`, so a service evaluates its machines
once.

`server` is an internal `deferredModule` that the contract imports on each of
its servers, so the contract keeps the names and number of its machines to
itself. `selfLib.test.contract` (`src/nix/test/contract.nix`) holds what every
contract shares: the options above, the servers and DNS names (`base`), and the
test module an implementation plugs in with (`implementation`). An
implementation that needs more from the test, like a helper server, passes it as
`test`, which can also be a function of the test config, for an implementation
that reads something the contract makes, like the address of the STUN server of
the VPN contract. `base` takes a `dnsHelper` switch. It cannot follow from
whether there are names to map, because the names come from the machines, and
which machines exist depends on the helper.

Writing this down showed a leak that the client will hit. Patroni makes the
credentials of an app only on machines that run Patroni, so an app on any other
machine cannot be registered at all: its `toh.meta.database.instances` entry
points at a Patroni user that does not exist there. Each contract chunk checks
and fixes this for its own capability. The fix is the same everywhere: the
machine that registers an app installs its credentials, and the machines of the
service keep their own copy for setting it up. Patroni, Valkey, Garage and Maddy
needed it.

### Tests

**Decided**: containers first, starting in step 2. Step 1 leaves the tests
alone, and they may stop working while the modules are ported. Running container
tests needs these settings on the machine that builds them (from the NixOS 26.05
manual):

```nix
{
  nix.settings = {
    auto-allocate-uids = true;
    extra-system-features = [ "uid-range" ];
    experimental-features = [
      "auto-allocate-uids"
      "cgroups"
    ];
  };
}
```

Containers share the host kernel. By the NixOS manual, they cannot:

- load kernel modules,
- run setuid binaries or switch to a specialisation,
- use many of systemd's sandboxing options such as `ProtectSystem=`.

What the tests ran into, and how they get around it:

- the VPN needs `/dev/net/tun`, which the host passes into the build sandbox
  with `extra-sandbox-paths`; with it the test driver also links the containers
  to its virtual switch through TAP devices,
- chrony cannot set the clock, so it runs with `-x`, and a VM test of tier 3
  sets the real clock,
- Ceph cannot make loop devices, so OSDs keep their data in a plain file,
- `ceph-fuse` needs `/dev/fuse`, which the host passes into the build sandbox
  with `extra-sandbox-paths`.

The [plan](./plan.md#container-readiness) sorts every test by this.

### Kubernetes under Nix

**Open** since 2026-12-10, until step 11 of the plan decides it. Nix would keep
deciding what exists and building it: the images, the machines, the secrets
through sops and cryl, and the CLI. Kubernetes, as k3s, would keep it running.
That saves code where an operator already knows the service: CloudNativePG
instead of Patroni, Rook instead of the bootstrap of Ceph, Services for much of
the routing, cert-manager for the PKI, and Jobs and leases for what runs on one
machine only. What stays ours either way: the capabilities and contracts, the
fault tests, cryl, the CLI, the restore of the whole cluster, and every service
without a mature operator, like Synapse, Maddy, Forgejo and Samba. A service
mesh would give the apps that people add on top the same TLS and access rules as
the stack.

What the experiment has to measure:

- **etcd stays.** k3s with three servers runs its own etcd, and its leases sit
  on it, so the paused leader of step 8 is still there, one layer down, where it
  is harder to patch.
- **Storage.** The OSDs of Ceph need block devices, which the container tests do
  not have.
- **Images.** The tests have no network, so every image comes from the store,
  pinned or built with Nix, and invariant 1 covers them too.
- **Faults mean something else.** Kubernetes moves the pods off a dead node, by
  default after about five minutes, so the tests get slower unless that is
  tuned, and freeze has to reach the nested namespaces of the pods.
- **Secrets.** Kubernetes keeps its Secrets in the etcd of every server, which
  breaks invariant 3. Serving them to pods from OpenBao instead makes OpenBao
  something everything needs at runtime, where today it is a copy.
- **The juggling moves.** For a service with an operator, the knowledge is in
  the operator. For one without, it is the manifests, Kubernetes and the service
  instead of the module, systemd and the service.

## Open questions

None of these block step 1.

1. **Which observability stack?** Answered on 2026-11-21, see
   [the decision](#decisions).
2. **Which people are static and which are dynamic?** Asked on 2026-11-28. Some
   people are part of the infrastructure, like the admins, and belong in the
   configuration of a deployment. Others come and go, like interns, and belong
   in LLDAP only, added at runtime. Something has to say which is which, and
   what each kind gets. For now Forgejo makes an account for anyone who logs in
   through Authelia, and Maddy has mailboxes only for the apps, so a person
   added at runtime gets no mail; that includes the code Authelia mails before
   one registers a second factor.
