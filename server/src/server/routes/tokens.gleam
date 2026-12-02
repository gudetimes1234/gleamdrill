//// Personal API tokens: list, create and revoke. Every handler here needs a
//// signed-in session (`web.require_session`), never a token, so a leaked
//// token cannot mint another or revoke its owner's.

import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/list
import server/auth
import server/web.{type Context}
import wire
import wisp
import youid/uuid

/// GET lists, POST creates, DELETE `?id=` revokes.
pub fn tokens(request: wisp.Request, context: Context) -> wisp.Response {
  case request.method {
    http.Get -> list_tokens(request, context)
    http.Post -> create(request, context)
    http.Delete -> revoke(request, context)
    _ -> wisp.method_not_allowed([http.Get, http.Post, http.Delete])
  }
}

fn list_tokens(request: wisp.Request, context: Context) -> wisp.Response {
  use user <- web.require_session(request, context)
  case auth.list_api_tokens(context.db, user) {
    Ok(tokens) ->
      web.json_ok(
        json.object([#("tokens", json.array(tokens, wire.api_token_to_json))]),
      )
    Error(failure) -> web.auth_error(failure)
  }
}

fn create(request: wisp.Request, context: Context) -> wisp.Response {
  use user <- web.require_session(request, context)
  use body <- wisp.require_json(request)
  case decode.run(body, wire.api_token_request_decoder()) {
    Error(_) ->
      web.error(
        422,
        "invalid_body",
        "Expected a name and a scope of \"read\" or \"write\".",
      )
    Ok(wire.ApiTokenRequest(name:, scope:)) ->
      case auth.create_api_token(context.db, user, name, scope) {
        Ok(created) ->
          wire.created_api_token_to_json(created)
          |> json.to_string
          |> wisp.json_response(201)
        Error(failure) -> web.auth_error(failure)
      }
  }
}

fn revoke(request: wisp.Request, context: Context) -> wisp.Response {
  use user <- web.require_session(request, context)
  let id = case list.key_find(wisp.get_query(request), "id") {
    Ok(raw) -> uuid.from_string(raw)
    Error(Nil) -> Error(Nil)
  }
  case id {
    Error(Nil) -> web.error(422, "invalid_id", "Expected ?id=<token id>.")
    Ok(id) ->
      case auth.revoke_api_token(context.db, user, id) {
        Ok(Nil) -> wisp.no_content()
        Error(failure) -> web.auth_error(failure)
      }
  }
}
