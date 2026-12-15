# NOTE: the help of the script lists every command whose name starts with its
# name, `toh`, as one of its commands, so the commands for the script itself
# are named apart from it

# The name of the script, like `toh`
def "application name" [] {
  $env.CURRENT_FILE | path basename
}

# The file of the script, which runs it again
def "application file" [] {
  $env.CURRENT_FILE
}
