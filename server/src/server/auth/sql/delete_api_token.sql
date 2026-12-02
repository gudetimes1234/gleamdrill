-- Revokes one of a user's personal API tokens. Answers with the id when a
-- row went, so revoking someone else's token reads as not found.
delete from api_tokens
 where id = $1
   and user_id = $2
returning id
