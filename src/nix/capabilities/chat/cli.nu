use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let chat_capability = r#'{{{TOH_CLI_CHAT}}}'# | from json

# Show the latest messages in the room of one of the users of the chat, read
# as that user, through the client API of Matrix
def "main chat" [
  --user: string # The user whose room to read
  --limit: int = 10 # How many of the latest messages to show
] {
  toh-cli action {
    chat-with $user {|session|
      let room = chat-room $session
      let path = (
        $"/rooms/($room | url encode --all)/messages"
        + $"?dir=b&limit=($limit)"
      )
      let messages = (toh-cli external execute "chat-messages"
        $"Reading the messages of ($session.login.room)"
        (chat-request $session $path)
        --subject $session.user)
        | from json
        | get chunk
        | where type == "m.room.message"
        | reverse
        | each {|event|
            {
              sender: $event.sender
              body: ($event.content.body? | default "")
              sent: ($event.origin_server_ts * 1_000_000 | into datetime)
            }
          }
      (toh-cli output "chat-messages"
        { room: $session.login.room, messages: $messages }
        --subject $session.user)
    }
  }
}

# Send a message to the room of one of the users of the chat, as that user
def "main chat send" [
  message?: string # What to send, asked for when missing
  --user: string # The user whose room to send it to
] {
  toh-cli action {
    let message = toh-cli ask "the message" --value $message
    chat-with $user {|session|
      let room = chat-room $session
      let path = (
        $"/rooms/($room | url encode --all)/send/m.room.message/"
        + (random uuid)
      )
      let what = $"Sending a message to ($session.login.room)"
      toh-cli change $what {
        (toh-cli external execute "chat-send" $what
          (chat-request $session $path --method PUT --body)
          --subject $session.user
          --stdin ({ msgtype: "m.text", body: $message } | to json))
          | ignore
        (toh-cli output "chat-sent"
          { room: $session.login.room, message: $message }
          --subject $session.user)
      }
    }
  }
}

# Runs the body with a session of the chat as the user, and logs out after it,
# also when it fails, so that no session of the CLI is left on the server
#
# NOTE: the password goes to curl on stdin and the token in a header file, so
# neither is on a command line
def --env chat-with [user: any, body: closure] {
  let logins = $chat_capability.logins
  let user = toh-cli pick "chat user" ($logins | columns) --value $user
  let login = $logins | get $user
  let password = toh-cli external secret "chat-password" $login.password
  let authority = (toh-cli external secret-file "chat-authority"
    $chat_capability.authority)
  let request = {
    type: "m.login.password"
    identifier: { type: "m.id.user", user: $login.name }
    password: $password
    initial_device_display_name: "toh CLI"
  }
  let answer = (toh-cli external execute "chat-login"
    $"Logging in to the chat as ($login.name)"
    [curl --silent --show-error --fail-with-body --cacert $authority
      --json @- $"(chat-api)/login"]
    --subject $user
    --stdin ($request | to json)
    --secret)
  let token = try {
    $answer | from json | get access_token
  } catch {|error|
    toh-cli stop-on-interrupt $error
    error make { msg: $"The chat answered the login of ($login.name) with no token" }
  }
  let session = {
    user: $user
    login: $login
    authority: $authority
    header: (toh-cli private-file "chat-authorization"
      $"Authorization: Bearer ($token)")
  }

  let result = try {
    do --env $body $session
  } catch {|error|
    toh-cli stop-on-interrupt $error
    chat-logout $session
    error make { msg: $error.msg }
  }
  chat-logout $session
  $result
}

def chat-logout [session: record] {
  (toh-cli external execute "chat-logout"
    $"Logging out of the chat as ($session.login.name)"
    (chat-request $session "/logout" --method POST)
    --subject $session.user)
    | ignore
}

# The id of the room of the user of the session, by its alias
def chat-room [session: record]: nothing -> string {
  (toh-cli external execute "chat-room"
    $"Finding the room ($session.login.room)"
    (chat-request $session
      $"/directory/room/($session.login.room | url encode --all)")
    --subject $session.user)
    | from json
    | get room_id
}

def chat-request [
  session: record
  path: string
  --method: string = "GET"
  --body # Whether it sends JSON from stdin
]: nothing -> list<string> {
  let body = if $body { [--json @-] } else { [] }
  [curl --silent --show-error --fail-with-body --cacert $session.authority
    --header $"@($session.header)" --request $method ...$body
    $"(chat-api)($path)"]
}

def chat-api []: nothing -> string {
  $"($chat_capability.url)/_matrix/client/v3"
}
