# NOTE: the invariants of the design that a test checks on its running
# machines, after its own commands, when its services are up; the values of
# the test come in as JSON, and the test calls invariant_check with its
# machines by name

# NOTE: under names of their own, because the test commands may import the
# same modules, and the linter of the driver refuses that twice
import ipaddress as invariant_ipaddress
import json as invariant_json
import re as invariant_re
import subprocess as invariant_subprocess

# NOTE: a raw string, because JSON escapes every quote in it, so nothing in
# it can end the string early
invariant_settings = invariant_json.loads(r"""{{{TOH_INVARIANT_SETTINGS}}}""")


def invariant_check(machines):
  checks = invariant_settings["checks"]
  data = invariant_settings["machines"]
  report = InvariantReport()

  if checks["secrets"]["enable"]:
    for name, machine in machines.items():
      invariant_check_secrets(report, machine, name, data[name]["secretPaths"])

  if checks["ports"]["enable"]:
    for name, machine in machines.items():
      invariant_check_ports(report, machine, name, data[name]["firewall"])

  if checks["sops"]["enable"]:
    lines = {}
    for name, machine in machines.items():
      lines.update(invariant_secret_lines(machine, name, data[name]["secrets"]))
    invariant_check_store(report, lines)

  if checks["leastPrivilege"]["enable"]:
    for name, machine in machines.items():
      invariant_check_least_privilege(report, machine, name, data[name])

  if checks["tls"]["enable"]:
    for name, machine in machines.items():
      invariant_check_tls(report, machine, name)

  report.finish()


class InvariantReport:
  def __init__(self):
    self.findings = []
    self.warnings = []

  def found(self, name, text):
    self.findings.append(f"{name}: {text}")

  def warned(self, name, text):
    self.warnings.append(f"{name}: {text}")

  # NOTE: a check that is not strict shows what it finds in the log and
  # does not fail the test, for an invariant that does not hold yet
  def either(self, strict):
    return self.found if strict else self.warned

  def finish(self):
    if self.warnings:
      print("Invariants not held yet:\n" + "\n".join(self.warnings))
    assert not self.findings, "Invariants broken:\n" + "\n".join(self.findings)


def invariant_check_secrets(report, machine, name, paths):
  if not paths:
    return
  quoted = " ".join(f"'{path}'" for path in paths)
  # NOTE: a secret may be gone on purpose, like the age key that is
  # shredded after its use, so missing paths are left out
  _, output = machine.execute(
    f"find -L {quoted} -maxdepth 0 -perm /o=rwx 2>/dev/null"
  )
  for path in output.split():
    report.found(name, f"other users may use the secret {path}")


def invariant_check_ports(report, machine, name, firewall):
  low, high = (
    int(port)
    for port in machine.succeed(
      "cat /proc/sys/net/ipv4/ip_local_port_range"
    ).split()
  )
  for protocol, address, port, process in invariant_listeners(machine):
    # NOTE: udp clients bind ports of the ephemeral range to get their
    # answers, and these show up like listeners
    if protocol == "udp" and low <= port <= high:
      continue
    processes = invariant_re.findall(r'"([^"]+)"', process)
    if protocol == "udp" and any(
      punching in firewall["holePunchers"] for punching in processes
    ):
      continue
    ports = firewall[protocol]
    ranges = firewall[f"{protocol}Ranges"]
    if port in ports or any(start <= port <= end for start, end in ranges):
      continue
    report.found(
      name,
      f"{protocol} {address}:{port} listens but is not open in the firewall {process}",
    )


# NOTE: invariant 2, as far as a test sees it: no secret made from sops ends
# up in the store, outside of the sops files; the longest line of a secret
# that is not a line of its template stands for it
def invariant_secret_lines(machine, name, secrets):
  minimum = invariant_settings["checks"]["sops"]["minimumLength"]
  lines = {}
  for secret in secrets:
    path = secret["path"]
    status, content = machine.execute(f"cat '{path}'")
    if status != 0:
      continue
    template = set(secret["template"])
    candidates = [
      line.strip()
      for line in content.splitlines()
      if line.strip() not in template
    ]
    line = max(candidates, key=len, default="")
    if len(line) >= minimum:
      lines[line] = f"{name}: {path}"
  return lines


def invariant_check_store(report, lines):
  if not lines:
    return
  with open(invariant_settings["storePaths"]) as store_paths:
    searched = [
      path.strip()
      for path in store_paths
      if path.strip() != invariant_settings["sopsPackage"]
    ]
  found = invariant_subprocess.run(
    [
      "grep",
      "--recursive",
      "--fixed-strings",
      "--text",
      "--only-matching",
      "--null",
      "--file=-",
      *searched,
    ],
    input="\n".join(lines).encode(),
    capture_output=True,
    check=False,
  )
  # NOTE: grep says 1 when nothing matches and 2 on errors
  if found.returncode > 1:
    report.found("store", found.stderr.decode(errors="replace"))
  for match in found.stdout.decode(errors="replace").splitlines():
    path, _, line = match.partition("\0")
    secret = lines.get(line, "a secret")
    report.found("store", f"{path} holds {secret}")


# NOTE: sops encrypts the values and leaves the keys readable, and every key
# of the file is a line of its own at the top
def invariant_check_least_privilege(report, machine, name, data):
  strict = invariant_settings["checks"]["leastPrivilege"]["strict"]
  content = machine.succeed(f"cat '{data['sopsFile']}'")
  if content.lstrip().startswith("{"):
    held = set(invariant_json.loads(content))
  else:
    held = set(
      invariant_re.findall(r"^([^\s#:][^:]*):", content, invariant_re.MULTILINE)
    )
  for key in sorted(held - set(data["keys"]) - {"sops"}):
    if key in data["others"]:
      report.found(
        name, f"the sops file holds {key}, a secret of another machine"
      )
      continue
    text = f"the sops file holds {key}, which the machine does not use"
    report.either(strict)(name, text)


def invariant_check_tls(report, machine, name):
  strict = invariant_settings["checks"]["tls"]["strict"]
  # NOTE: a server like envoy listens on one port with a socket per worker,
  # so a port is tried once
  tried = set()
  for protocol, address, port, process in invariant_listeners(machine):
    if protocol != "tcp" or (address, port) in tried:
      continue
    tried.add((address, port))
    host = "127.0.0.1" if address in ("*", "0.0.0.0", "::") else address
    target = f"[{host}]:{port}" if ":" in host else f"{host}:{port}"
    if invariant_speaks_tls(machine, target, "") or invariant_speaks_tls(
      machine, target, "-starttls postgres"
    ):
      continue
    text = f"tcp {address}:{port} does not speak TLS {process}"
    report.either(strict)(name, text)


# NOTE: only tcp, and only TLS from the first byte or after the request of
# postgres; a server that answers a handshake with an alert speaks TLS, it
# only wants more of the client
def invariant_speaks_tls(machine, target, starttls):
  timeout = invariant_settings["checks"]["tls"]["timeout"]
  openssl = invariant_settings["openssl"]
  status, output = machine.execute(
    f"timeout {timeout} {openssl} s_client -connect {target} {starttls} </dev/null 2>&1"
  )
  return status == 0 or " alert " in output


# NOTE: both protocols every time, because ss leaves out the column of the
# protocol when it is asked about only one
def invariant_listeners(machine):
  listeners = machine.succeed(
    "ss --listening --numeric --tcp --udp --processes --no-header"
  )
  for line in listeners.splitlines():
    fields = line.split()
    address, _, port = fields[4].rpartition(":")
    address = address.strip("[]").split("%")[0]
    if address != "*":
      ip = invariant_ipaddress.ip_address(address)
      mapped = getattr(ip, "ipv4_mapped", None)
      if (mapped or ip).is_loopback:
        continue
    yield fields[0], address, int(port), " ".join(fields[6:])
