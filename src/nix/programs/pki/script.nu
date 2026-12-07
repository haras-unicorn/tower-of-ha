let certdata = r#'{{{TOH_PKI_CERTDATA}}}'#
let certificates = r#'{{{TOH_PKI_CERTIFICATES}}}'# | from json
let certificate_files = r#'{{{TOH_PKI_CERTIFICATE_FILES}}}'# | from json
let blocklist = r#'{{{TOH_PKI_BLOCKLIST}}}'# | from json
let bundle_output = r#'{{{TOH_PKI_BUNDLE_OUTPUT}}}'#
let bundle_path = r#'{{{TOH_PKI_BUNDLE_PATH}}}'#
let p11kit_path = r#'{{{TOH_PKI_P11KIT_PATH}}}'#

# Builds the bundle of the certificate authorities and its p11-kit trust, from
# the certificates of Nixpkgs and the ones of the system, also those added at
# runtime, and installs them
def main [] {
  let work = mktemp --directory
  let failure = try {
    build $work
    install $work
    null
  } catch { |error|
    $error
  }

  rm --recursive --force $work
  if $failure != null {
    error make { msg: $failure.msg }
  }
}

def build [work: string] {
  print --stderr "Building CA bundle..."

  let extra_bundle = $"($work)/extra.crt"
  (
    [($certificates | str join "\n")]
      | append ($certificate_files | each { |file| open --raw $file })
      | str join ""
      | save $extra_bundle
  )

  let blocklist_file = $"($work)/blocklist.txt"
  $blocklist | str join "\n" | save $blocklist_file

  mkdir $"($work)/unbundled" $"($work)/hashed"
  (buildcatrust
    --certdata_input $certdata
    --ca_bundle_input $extra_bundle
    --blocklist $blocklist_file
    --ca_bundle_output $"($work)/ca-bundle.crt"
    --ca_standard_bundle_output $"($work)/ca-no-trust-rules-bundle.crt"
    --ca_unpacked_output $"($work)/unbundled"
    --ca_hashed_unpacked_output $"($work)/hashed"
    --p11kit_output $"($work)/ca-bundle.trust.p11-kit")

  print --stderr "CA bundle successfully built..."
}

def install [work: string] {
  install file $"($work)/($bundle_output)" $bundle_path
  install file $"($work)/ca-bundle.trust.p11-kit" $p11kit_path
  print --stderr "CA bundle successfully installed..."
}

# Copies the file next to the target and then moves it over the target, so
# that the target is never half written
def "install file" [source: string, target: string] {
  let folder = $target | path dirname
  mkdir $folder
  ^chmod 755 $folder

  cp $source $"($target).new"
  mv $"($target).new" $target
  ^chmod 644 $target
}
