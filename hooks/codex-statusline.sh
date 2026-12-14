#!/bin/sh
# Codex status line provider for session-bar: a stdio MCP server for Codex's "Custom status line" (/experimental).
# On each resources/read Codex passes the shown thread's snapshot in params._meta["com.openai/codex-statusline-state"],
# and this answers with the same two lines as the Claude status line (statusline.jq), as a Codex UI tree.
# One jq process serves the whole session: one JSON-RPC request per line in, one reply per line out.

exec jq -nRc --unbuffered -L "$(dirname "$0")" '
  include "statusline";

  def uri: "ui://session-bar/statusline";
  def tool:
    { name: "statusline",
      title: "SessionBar",
      description: "Draws the SessionBar status line in the Codex footer. Calling it does nothing useful.",
      inputSchema: {type: "object", properties: {}},
      _meta: {"openai/ui": {entrypoints: [{type: "statusline", resourceUri: uri}]}} };

  def footer: try (codex_view | layout | ui_tree) catch null;

  def respond:
    .method as $m | (.params // {}) as $p
    | if $m == "initialize" then
        {protocolVersion: "2025-06-18", capabilities: {tools: {}, resources: {}}, serverInfo: {name: "session-bar", version: "1"}}
      elif $m == "ping" then {}
      elif $m == "tools/list" then {tools: [tool]}
      elif $m == "tools/call" then
        if $p.name == "statusline" then {content: [{type: "text", text: "The status line resource is \(uri)."}]}
        else error("params") end
      elif $m == "resources/list" then {resources: [{name: "statusline", uri: uri, mimeType: "application/json"}]}
      elif $m == "resources/templates/list" then {resourceTemplates: []}
      elif $m == "resources/read" then
        if $p.uri == uri then
          {contents: [{uri: uri, mimeType: "application/json",
                       text: ($p._meta["com.openai/codex-statusline-state"] // {} | footer | tojson)}]}
        else error("params") end
      else error("method") end;

  inputs
  | select(test("\\S"))
  | (try [fromjson] catch null) as $parsed
  | if $parsed == null then {jsonrpc: "2.0", id: null, error: {code: -32700, message: "Parse error"}}
    else $parsed[0] as $r
    | if ($r | type) != "object" then {jsonrpc: "2.0", id: null, error: {code: -32600, message: "Invalid request"}}
      elif ($r.method | type) != "string" then {jsonrpc: "2.0", id: ($r.id // null), error: {code: -32600, message: "Invalid request"}}
      elif ($r | has("id") | not) then empty
      else {jsonrpc: "2.0", id: $r.id}
           + (try {result: ($r | respond)}
              catch (if . == "method" then {error: {code: -32601, message: "Method not found"}}
                     else {error: {code: -32602, message: "Invalid parameters"}} end))
      end
    end
'
