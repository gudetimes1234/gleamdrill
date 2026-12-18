-module(coachd_ffi).
-export([encode_dynamic/1, unique/0, my_notes/1, find_my_notes/1,
         local_date/1, plain_arguments/0, on_path/1]).

%% A decoded JSON value (as gleam_json leaves it: OTP json terms) back to
%% JSON text.
encode_dynamic(Term) ->
    iolist_to_binary(json:encode(Term)).

unique() ->
    erlang:unique_integer([positive, monotonic]).

%% The "## My notes" section of a memory page: from the heading (at the start
%% of a line) to the end of the file, byte for byte.
my_notes(Bin) ->
    case find_my_notes(Bin) of
        {ok, Notes} -> Notes;
        {error, nil} -> <<"## My notes\n">>
    end.

%% The same, or {error, nil} if the file has no such section.
find_my_notes(<<"## My notes", _/binary>> = Bin) ->
    {ok, Bin};
find_my_notes(Bin) ->
    case binary:match(Bin, <<"\n## My notes">>) of
        {Pos, _} -> {ok, binary:part(Bin, Pos + 1, byte_size(Bin) - Pos - 1)};
        nomatch -> {error, nil}
    end.

%% The local calendar date of a unix time in milliseconds: {Y, M, D}.
local_date(Ms) ->
    {Date, _Time} = calendar:system_time_to_local_time(Ms, millisecond),
    Date.

%% The arguments after `-extra` on erl's command line (entrypoint.sh run's
%% arguments), as binaries.
plain_arguments() ->
    [unicode:characters_to_binary(A) || A <- init:get_plain_arguments()].

%% Whether Program is found on PATH.
on_path(Program) ->
    os:find_executable(binary_to_list(Program)) =/= false.
