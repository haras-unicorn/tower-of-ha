let version = r#'{{{TOH_CLI_VERSION}}}'#

# Get ToH CLI name and version
def "main version" []: nothing -> nothing {
  print (application name)
  print (application version)
}

def "application version" [] {
  $version
}
