# AGENTS.md

Tower Of HA (ToH) is a suite of NixOS modules that turns a few cheap machines
into one highly available, fully free service stack. A deployment imports the
modules on every machine and picks which services each machine runs. The
direction of the project is in `docs/design.md` and the order of work in
`docs/plan.md`; read both before larger changes, because much of the code is
being reshaped.

## Structure

The repository is a Nix flake built on
[haraspkgs](https://github.com/haras-unicorn/haraspkgs). `flake.nix` calls
`haraspkgs.lib.makeFlake` over `src/nix`, so every `.nix` file there is a
flake-parts module.

- `src/nix/lib/`: pure helpers and types, with their unit tests in the same file
  under `self.unitTests`.
- `src/nix/meta/`: the `toh.meta.*` options, which describe a machine and the
  cluster.
- `src/nix/cluster/`: one folder per concern that every machine of a cluster
  has, whatever it serves, behind the one switch `toh.meta.cluster.enable`, like
  the sops files of a deployment and the commands of the CLI that make them, or
  the readiness targets. What talks to a service of the cluster goes with its
  capability instead, like the commands of the secret store with `secrets`, and
  the CLI program keeps only its core.
- `src/nix/capabilities/`: one file per capability, or a folder when it has
  commands of the CLI, which are in its `cli.nu`, a part it registers in
  `self.lib.programs.cli.parts`; a capability is something other machines or
  people connect to over a known interface, with its options in
  `toh.capabilities.<name>` and its values in `self.lib.capabilities.<name>`. An
  implementation registers itself in `self.lib.implementations` from its
  `lib.nix`, and `self.lib.implementing` holds the helpers over that registry.
- `src/nix/implementations/`: one folder per implementation of a capability, a
  service that serves it, like Patroni for `database`. `default.nix` is the
  module, `test.nix` its NixOS tests, `contract.nix` its contract tests,
  `lib.nix` its values in `self.lib.services.<name>`, and other files are its
  parts and assets (Nushell scripts, for example). The design's anatomy of
  services and programs, and its capabilities and implementations, are the shape
  these folders and `meta` are moving to.
- `src/nix/services/`: one folder per service that implements no capability,
  because it serves nobody else, like NetworkManager or SSSD. Its folder is laid
  out like one of an implementation.
- `src/nix/programs/`: one folder per program, something a machine or a person
  runs that is no process of the cluster, like the `toh` CLI. Its `lib.nix`
  holds its values in `self.lib.programs.<name>`. The CLI keeps the Nushell
  module its commands build on, `toh-cli`, in its `library/`, which the dev
  shell finds through `NU_LIB_DIRS` too, and a fake cluster in `preview/`, which
  `dev preview` runs it against.
- `src/nu/`: the shared Nushell library of the scripts, which they load with
  `use toh *`. Every built script finds it through the `libraries` of
  `writeNushellApplication`, and the dev shell through `NU_LIB_DIRS`. It is a
  shared asset, and it is in `src/` and not in a top-level `assets/` so that all
  the source stays under `src/`.
- `src/nix/test/`: shared helpers and modules for the NixOS tests. Under
  `contracts/`, one contract test per capability; each implementation plugs
  itself in from its own `contract.nix` (see the design's contract shape). Under
  `servers/`, the helper servers that stand in for what is outside the cluster,
  like DNS, NTP or another Matrix server.
- `src/nix/dev/`: the dev shell and the scripts of its commands.
- `docs/`: the mdbook.

## Development

The dev shell loads through direnv. It provides one `dev` command:

- `dev format` formats everything.
- `dev check` runs spelling, markdown, `nil`, `deadnix`, `ruff` and
  generated-file checks, and the tests of the Nushell libraries.
- `dev test` runs the NixOS tests, see below.
- `dev preview` runs the CLI of the repository, put together from every part in
  `self.lib.programs.cli.parts`, against a fake cluster. The dev shell gives it
  their files from the root, so it reads them from the working tree and needs no
  build. Every part fakes its own in the file under its name in
  `self.lib.programs.cli.previews`, the `preview.toml` next to its `cli.nu`: the
  data its modules give it, and the answers of its calls that reach outside, by
  their id and subject, through a fake `system.nu`; those of the core and the
  shared ones are in `preview/answers.toml`. `--scenario <name>` changes some
  answers with a file of `preview/scenarios/`, like
  `dev preview --scenario cedar-down status`. `dev check` fails when a call site
  has no answer next to it or an answer no call site.

`nix flake check` runs the unit tests and the other checks, but not the NixOS
tests. Evaluating all of them in one process takes tens of GB of RAM, because
each test evaluates several full NixOS machines. So the tests are not flake
checks. Every test builds as `lib.<system>.nixosTests.<name>`. The tests per
fault of a service run the driver of its happy path, so they share one
evaluation of its machines (`lib.test.track`). `dev test` evaluates the tests
that share one evaluation in one `nix` process, a track, and every other test in
a process of its own, so the memory of an evaluation is freed when its track
ends; then it builds each test from its derivation, which evaluates nothing
again. `dev test --jobs <n>` runs `n` tracks at once and `--filter <regex>`
picks the tests whose names match, for example `--filter 'ceph|samba'`. Before
the totals, `dev test` prints the last `--tail` lines of the log of every failed
test. Every test it builds keeps GC roots in `result-test/<name>/`: `output`
when it passed, `input`, `input-1` and so on for its machines, driver and
script, and `build` for everything those are built from, like sources and cryl,
so a garbage collection deletes none of them, a change after one builds without
the network, and the next run replaces them. A test that only an agent built has
no roots. `dev test --prefetch` builds only what the picked tests need, and
keeps the roots of it, and runs none of them, for example to fill the store
again after a garbage collection of a store without those roots.
`dev test --compare <commit>` evaluates every test that matches `--filter`,
whatever its tier, at that commit and in the working tree, builds nothing, and
lists the tests whose derivation changed; a change that should leave every test
as it was, like a refactor, proves it that way, even after the store was garbage
collected. `dev profile <regex>` evaluates the tests whose names match, one per
process and then all in one, without the evaluation cache, and prints how long
each took and how much memory it used, to compare a change to the evaluation
before and after.

Every test sets its tier in `toh.test.tier`, by hand: tier 1 checks the happy
path, tier 2 makes the faults (every test that `self.lib.test.faultTests`
makes), and tier 3 runs on VMs. `dev test --tier <n>` runs the tests of tier `n`
and below, tier 1 by default, and `--all <regex>` runs every tier of the tests
whose names match. So work on one area runs, for example,
`dev test --all forgejo` for all its tests and tier 1 of the rest. CI runs tier
1, and a release all three.

A run of many tests takes longer than an agent's tool call may last. So the
agent runs one or two tests at a time, and the human runs bigger sweeps with
`dev test` and passes on the names of the failed tests; their logs are in
`nix log`. A single test builds and shows its log straight from the flake, with
`nix build` and `nix log` of `<flake>#lib.x86_64-linux.nixosTests.<name>`; no
extra flake is needed to reach it.

The tests are also memory hungry to run: each one boots several machines with
databases, filesystems and networks. A test that runs out of time under swapping
usually passes on its own. Tests run as containers; one that sets
`toh.test.kind = "vm"` says why in a `NOTE` comment. The CephFS tests, and the
tests of services that keep data on it, need `/dev/fuse` in the host's
`extra-sandbox-paths`, and the VPN tests need `/dev/net/tun`. When a service
needs something a container cannot give (the real clock, a kernel client), the
container test fakes it or uses a workaround, and a VM test of tier 3 covers the
real thing.

## Generated files

The dev shell writes `.gitignore`, `.gitattributes`, `.editorconfig`, `.envrc`,
`LICENSE.md`, `CODE_OF_CONDUCT.md` and `.github/workflows/*` on entry. Their
source of truth is `src/nix/dev/default.nix`; edit that, not the files.
`flake.lock` changes only through `nix flake lock` or `nix flake update`.

## Project rules

- Secrets are generated by cryl, through its own options: `cryl.runSteps` for
  what the machines of a run share, `cryl.machineSteps` for what one machine
  has, which brings what it needs from the run with `selfLib.cryl.fromRun`. The
  sops files of a deployment are the source of truth; nothing else may hold a
  secret that is not in them. Never write a secret into Nix code.
- A module sets the secrets it reads in `sops.secrets` of sops-nix, with a mode
  of `selfLib.sops.modes`; only a secret that everyone may read, like a
  certificate, has the `public` one.
- Services find each other through `toh.meta.*` and `toh.capabilities.*`
  (endpoints, capabilities, readiness targets), not through hard-coded hosts or
  ports.
- Every port a service sets or opens is registered in `toh.meta.ports`, so that
  two services on one machine that want one port make it fail to evaluate. A
  port that the module sets is an option of the service; one that the software
  takes by default is only registered. The TCP ports Envoy takes for proxied
  services are the exception: they are in `at` and an assertion of Envoy checks
  them, see the design.
- A `kv` app numbers its databases from a port of its own service, like Forgejo
  with `3000` to `3002` from its HTTP port, and registers them in
  `toh.capabilities.kv.databases`, which fails to evaluate when two apps of the
  cluster take one database. In `toh.capabilities.kv.apps` the app gives the
  name it registered, not the number.
- A command of the CLI reaches outside of it, to a program, a secret or a mount,
  only through `toh-cli external <command>`, whose first argument is the id of
  the call site: a fixed string in its own words, like `"status-systemd"`, on
  the same line, which no data makes. What differs between the calls of one
  site, like the machine, goes in `--subject`. `dev preview` fakes the calls by
  their id and subject.
- A command of the CLI shows what it finds through
  `toh-cli output "<tag>" --subject <x> $record`, with a fixed tag on the same
  line, and the template `<tag>.mustache` next to its `cli.nu` makes Markdown of
  the record; the templates of the core are in `src/nix/programs/cli/`.
  `dev check` fails when a tag has no template or a template no tag. A command
  that passes a program through shows what the program printed in a code block,
  and a pipe gets it as it is, through `--pipe`.
- A command of the CLI has no required positionals, because Nushell refuses a
  command without them before it runs, even for `--help`. What is missing is
  picked with `toh-cli pick` when there is a list to pick from, and asked for
  with `toh-cli ask` otherwise, which says to pass it when nobody can answer.
- Every service runs on more than one machine. A service that allows only one
  active process gets failover, for example through an etcd lease.
- Only free software, in every closure.

## Workflow

Work happens on a branch in small commits that are reviewed one at a time. CI
runs `dev check`, `nix flake check` and `dev test`.

When a chunk of `docs/plan.md` is done, the plan records what was done, under
that chunk and with the date, in the same change. The plan is the log of what
happened to the work, so it also says when something changed on the way.

### Review phase (temporary)

While `fix/modernize` is in its big-changes phase, the human skims the log and
the diffs instead of reviewing every line. A skim checks only two things: that
the tests really run, and that nothing reaches the internet when it should not.
So the agent commits every change it makes as soon as it is done, without
waiting for the human to read it first. Once the shape of most things is
settled, careful review starts, in rounds of review and fix until the human is
satisfied. Remove this section then.
