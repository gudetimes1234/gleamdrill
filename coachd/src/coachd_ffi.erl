-module(coachd_ffi).
-export([setup_io/0, get_line/0, put_line/1, log/1, halt/1, rescue/1,
         encode_dynamic/1, unique/0, my_notes/1]).

%% stdin and stdout carry the protocol as UTF-8 binaries. Logger reports
%% (a run crashing, the supervisor restarting it) would go to stdout by
%% default and break the protocol, so the default handler moves to stderr.
setup_io() ->
    ok = io:setopts(standard_io, [binary, {encoding, unicode}]),
    _ = io:setopts(standard_error, [{encoding, unicode}]),
    case logger:get_handler_config(default) of
        {ok, Config} ->
            _ = logger:remove_handler(default),
            Keep = maps:with([level, filters, filter_default, formatter], Config),
            _ = logger:add_handler(default, logger_std_h,
                                   Keep#{config => #{type => standard_error}}),
            nil;
        _ ->
            nil
    end.

%% One line from stdin without its line ending, or {error, nil} at the end.
%% Blocks only the calling process.
get_line() ->
    case io:get_line(standard_io, "") of
        eof -> {error, nil};
        {error, _} -> {error, nil};
        Line when is_binary(Line) -> {ok, string:trim(Line, trailing, "\r\n")};
        Line when is_list(Line) ->
            {ok, string:trim(unicode:characters_to_binary(Line), trailing, "\r\n")}
    end.

%% One line to stdout. io:put_chars returns once the io server has it, so
%% lines from different processes never interleave.
put_line(Line) ->
    ok = io:put_chars(standard_io, [Line, $\n]),
    nil.

log(Text) ->
    _ = io:put_chars(standard_error, [<<"coachd: ">>, Text, $\n]),
    nil.

halt(Status) ->
    erlang:halt(Status).

%% Run F, turning any exception or exit into {error, Description}.
rescue(F) ->
    try {ok, F()}
    catch Class:Reason ->
        {error, unicode:characters_to_binary(
                  io_lib:format("~p: ~0p", [Class, Reason]))}
    end.

%% A decoded JSON value (as gleam_json leaves it: OTP json terms) back to
%% JSON text.
encode_dynamic(Term) ->
    iolist_to_binary(json:encode(Term)).

unique() ->
    erlang:unique_integer([positive, monotonic]).

%% The "## My notes" section of a memory page: from the heading (at the start
%% of a line) to the end of the file, byte for byte.
my_notes(<<"## My notes", _/binary>> = Bin) ->
    Bin;
my_notes(Bin) ->
    case binary:match(Bin, <<"\n## My notes">>) of
        {Pos, _} -> binary:part(Bin, Pos + 1, byte_size(Bin) - Pos - 1);
        nomatch -> <<"## My notes\n">>
    end.
