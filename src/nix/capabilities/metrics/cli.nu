use toh-cli

# NOTE: the parts of the CLI are one script, so the name is its own
let metrics_capability = r#'{{{TOH_CLI_METRICS}}}'# | from json

# Ask the metrics of the cluster a query in the language of Prometheus, like
# `toh metrics 'up == 0'`, and show the value of every series it returns now
def "main metrics" [
  query?: string # The query, asked for when missing
] {
  toh-cli action {
    let query = toh-cli ask "the query, like up == 0" --value $query
    let authority = (toh-cli external secret-file "metrics-authority"
      $metrics_capability.authority)
    let answer = (toh-cli external execute "metrics-query"
      $"Asking the metrics ($query)"
      [curl --silent --show-error --fail-with-body --cacert $authority
        --get --data-urlencode $"query=($query)"
        $"($metrics_capability.url)/api/v1/query"])
      | from json
    (toh-cli output "metrics-query"
      { query: $query, series: (metrics-series $answer.data) })
  }
}

# Every series of an answer with its labels and its value; a scalar or a
# string is one series without labels
def metrics-series [data: record]: nothing -> list<record> {
  match $data.resultType {
    "vector" => ($data.result | each {|series|
      { labels: (metrics-labels $series.metric), value: ($series.value | last) }
    })
    "matrix" => ($data.result | each {|series|
      {
        labels: (metrics-labels $series.metric)
        value: ($series.values | last | last)
      }
    })
    _ => [{ labels: "", value: ($data.result | last | into string) }]
  }
}

def metrics-labels [metric: record]: nothing -> string {
  $metric | items {|name, value| $"($name)=\"($value)\"" } | str join ", "
}
