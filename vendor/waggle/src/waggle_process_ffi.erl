-module(waggle_process_ffi).
%% A long-lived OS program spoken to in lines: `waggle/process`.
-export([start/6, send_line/2, stop/1, os_pid/1]).

%% The longest piece of a line the port hands over at once; longer lines
%% arrive in pieces and are joined here.
-define(LINE_PIECE, 65536).

%% How long after the program exits its output may still arrive.
-define(CLOSE_GRACE, 200).

%% Used only to point stderr at a file before the program starts: the file
%% and the program with its arguments arrive as positional parameters, never
%% as shell text, and `exec` replaces the shell, so the port's OS process is
%% the program itself.
-define(ERR_WRAPPER, "err=$1; shift; exec \"$@\" 2>>\"$err\"").

%% Start Exe with Args in Cwd, with Env added to its environment. Stderr is
%% inherit | to_stdout | discard | {to_file, Path}. Deliver is called (in a
%% relay process) with {line, Text} for each line of stdout and {exited,
%% Status} when the program exits.
%%
%% The relay owns the port, so the program's stdin stays open as long as the
%% relay lives, whatever happens to the caller. It watches the caller (the
%% owner): when the owner ends, for any reason, the relay kills the program,
%% the processes under it and its process group, then ends too.
%%
%% -> {ok, Handle} | {error, Reason}
start(Exe, Args, Cwd, Env, Stderr, Deliver) ->
    Owner = self(),
    Ref = make_ref(),
    Exited = atomics:new(1, []),
    {Relay, Mon} =
        spawn_monitor(fun() ->
                              relay_init(Owner, Ref, Exe, Args, Cwd, Env,
                                         Stderr, Deliver, Exited)
                      end),
    receive
        {Ref, {ok, Port, OsPid}} ->
            demonitor(Mon, [flush]),
            {ok, {waggle_process, Relay, Port, OsPid, Exited}};
        {Ref, {error, Reason}} ->
            demonitor(Mon, [flush]),
            {error, Reason};
        {'DOWN', Mon, process, Relay, Reason} ->
            {error, describe(Reason)}
    end.

relay_init(Owner, Ref, Exe, Args, Cwd, Env, Stderr, Deliver, Exited) ->
    %% A port that dies sends an exit signal; the relay must outlive it to
    %% clean up.
    process_flag(trap_exit, true),
    OwnerMon = monitor(process, Owner),
    {Program, PortArgs, Extra} =
        case Stderr of
            inherit -> {Exe, Args, []};
            to_stdout -> {Exe, Args, [stderr_to_stdout]};
            discard -> {"/bin/sh", wrapped(<<"/dev/null">>, Exe, Args), []};
            {to_file, Path} -> {"/bin/sh", wrapped(Path, Exe, Args), []}
        end,
    PortEnv = [{unicode:characters_to_list(K), unicode:characters_to_list(V)}
               || {K, V} <- Env],
    try open_port({spawn_executable, Program},
                  [{args, PortArgs}, {cd, Cwd}, {env, PortEnv}, binary,
                   exit_status, {line, ?LINE_PIECE}, use_stdio, hide | Extra]) of
        Port ->
            {os_pid, OsPid} = erlang:port_info(Port, os_pid),
            Owner ! {Ref, {ok, Port, OsPid}},
            relay(#{port => Port, os_pid => OsPid, owner => OwnerMon,
                    deliver => Deliver, partial => [], exited => Exited,
                    running => true})
    catch
        _:Reason -> Owner ! {Ref, {error, describe(Reason)}}
    end.

wrapped(ErrPath, Exe, Args) ->
    ["-c", ?ERR_WRAPPER, "waggle-process", ErrPath, Exe | Args].

relay(#{port := Port, owner := OwnerMon, deliver := Deliver,
        partial := Partial} = S) ->
    receive
        {Port, {data, {noeol, Part}}} ->
            relay(S#{partial := [Part | Partial]});
        {Port, {data, {eol, Part}}} ->
            Deliver({line, line([Part | Partial])}),
            relay(S#{partial := []});
        {Port, {exit_status, Status}} ->
            %% The port can still hand over the end of its output after this:
            %% wait for it to close, or a moment if a process the program left
            %% behind keeps its stdout open.
            atomics:put(maps:get(exited, S), 1, 1),
            erlang:send_after(?CLOSE_GRACE, self(), {Port, closed_or_not}),
            relay(S#{running := false, status => Status});
        {'EXIT', Port, _} ->
            relay(exited(S));
        {Port, closed_or_not} ->
            relay(exited(S));
        {stop, From, Tag} ->
            finish(S),
            From ! {Tag, stopped};
        {'DOWN', OwnerMon, process, _, _} ->
            finish(S);
        _ ->
            relay(S)
    end.

%% Report the exit once: a last line with no newline after it, then Exited.
%% Nothing more is reported after it.
exited(#{status := Status, deliver := Deliver, partial := Partial} = S) ->
    case Partial of
        [] -> ok;
        _ -> Deliver({line, line(Partial)})
    end,
    Deliver({exited, Status}),
    maps:remove(status, S#{partial := [], deliver := fun(_) -> nil end});
exited(S) ->
    S.

line(Parts) ->
    Bin = iolist_to_binary(lists:reverse(Parts)),
    Text = case Bin of
               <<B:(byte_size(Bin) - 1)/binary, "\r">> -> B;
               _ -> Bin
           end,
    waggle_command_ffi:to_utf8(Text).

%% Kill the program and every process under it (if it still runs), then its
%% process group, which holds children it left behind; close the port.
finish(#{port := Port, os_pid := OsPid, running := Running,
         exited := Exited}) ->
    atomics:put(Exited, 1, 1),
    case Running of
        true -> waggle_command_ffi:kill_tree(OsPid);
        false -> ok
    end,
    waggle_command_ffi:kill_group(OsPid),
    try port_close(Port) catch _:_ -> ok end,
    ok.

os_pid({waggle_process, _Relay, _Port, OsPid, _Exited}) -> OsPid.

%% Line and a newline to its stdin. false once it has exited or been stopped.
send_line({waggle_process, _Relay, Port, _OsPid, Exited}, Line) ->
    case atomics:get(Exited, 1) of
        1 -> false;
        _ ->
            try port_command(Port, [Line, $\n]) of
                true -> true
            catch
                _:_ -> false
            end
    end.

%% Stop it and wait until it and its group are killed. Does nothing more
%% once it is stopped.
stop({waggle_process, Relay, _Port, _OsPid, _Exited}) ->
    Mon = monitor(process, Relay),
    Tag = make_ref(),
    Relay ! {stop, self(), Tag},
    receive
        {'DOWN', Mon, process, Relay, _} -> ok
    after 15000 ->
        exit(Relay, kill),
        receive {'DOWN', Mon, process, Relay, _} -> ok end
    end,
    %% The relay's answer, if it came before it ended.
    receive {Tag, stopped} -> ok after 0 -> ok end,
    nil.

describe(Reason) ->
    unicode:characters_to_binary(io_lib:format("~0p", [Reason])).
