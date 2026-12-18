-module(waggle_serve_ffi).
-export([setup/0, put_line/1, log/1, halt/1, start_reader/0, next_input/1,
         rescue/1]).

%% stdin and stdout carry UTF-8 text as binaries, and OTP's logger writes to
%% stderr instead of stdout.
setup() ->
    _ = io:setopts(standard_io, [binary, {encoding, unicode}]),
    _ = io:setopts(standard_error, [{encoding, unicode}]),
    waggle_ffi:log_to_stderr(),
    nil.

%% io:put_chars returns once the io server has the whole line, so lines
%% from different processes never interleave.
put_line(Line) ->
    ok = io:put_chars(standard_io, [Line, $\n]),
    nil.

log(Text) ->
    _ = io:put_chars(standard_error, [Text, $\n]),
    nil.

halt(Code) ->
    erlang:halt(Code, [{flush, true}]).

%% A process that reads stdin line by line and sends each line to the
%% caller, then eof. It is linked to the caller, so it ends with it.
start_reader() ->
    Owner = self(),
    Ref = make_ref(),
    _ = spawn_link(fun() -> read_lines(Owner, Ref) end),
    Ref.

read_lines(Owner, Ref) ->
    case io:get_line(standard_io, "") of
        eof ->
            Owner ! {waggle_serve_eof, Ref};
        {error, _} ->
            Owner ! {waggle_serve_eof, Ref};
        Line ->
            Owner ! {waggle_serve_line, Ref, chomp(Line)},
            read_lines(Owner, Ref)
    end.

%% (Not string:trim(Line, trailing, "\r\n"): that takes "\r\n" as one
%% grapheme and leaves a CRLF ending in place.)
chomp(Line) when is_binary(Line) ->
    S1 = case Line of
             <<A:(byte_size(Line) - 1)/binary, "\n">> -> A;
             _ -> Line
         end,
    case S1 of
        <<B:(byte_size(S1) - 1)/binary, "\r">> -> B;
        _ -> S1
    end;
chomp(Line) ->
    chomp(unicode:characters_to_binary(Line)).

%% The next line from the reader, or {error, nil} at the end of stdin.
next_input(Ref) ->
    receive
        {waggle_serve_line, Ref, Line} -> {ok, Line};
        {waggle_serve_eof, Ref} -> {error, nil}
    end.

rescue(F) ->
    try {ok, F()}
    catch Class:Reason:Stack ->
        {error, unicode:characters_to_binary(
                  io_lib:format("~p: ~0p~n~0p", [Class, Reason, Stack]))}
    end.
