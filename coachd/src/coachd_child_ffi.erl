-module(coachd_child_ffi).
%% A long-lived OS child process spoken to in lines: `coachd/child.gleam`.
%% Self-contained on purpose (waggle 0.3's `waggle/process` is to replace it).
-export([start/3, send_line/2, classify/2, kill_tree/1, os_pid/1]).

%% Start Program (a name on PATH or a path) with Args in Cwd. Its stdin is a
%% pipe the owner writes with send_line/2; its stdout comes to the calling
%% process (the owner) as port messages, which classify/2 reads; its stderr
%% is not captured (it goes to the daemon's stderr, a log).
%% -> {ok, {child, Port, OsPid}} | {error, Reason}
start(Program, Args, Cwd) ->
    case os:find_executable(binary_to_list(Program)) of
        false ->
            {error, <<"not found: ", Program/binary>>};
        Exe ->
            try open_port({spawn_executable, Exe},
                          [{args, Args}, {cd, Cwd}, binary, exit_status,
                           {line, 65536}, use_stdio, hide]) of
                Port ->
                    {os_pid, OsPid} = erlang:port_info(Port, os_pid),
                    {ok, {child, Port, OsPid}}
            catch
                _:Reason ->
                    {error, unicode:characters_to_binary(
                              io_lib:format("couldn't start: ~0p", [Reason]))}
            end
    end.

os_pid({child, _Port, OsPid}) -> OsPid.

%% One line to its stdin. false when it is gone.
send_line({child, Port, _}, Line) ->
    try port_command(Port, [Line, $\n]) of
        true -> true
    catch
        _:_ -> false
    end.

%% A message the owner received, read against Child:
%%   {line, Bin}   a whole line of its stdout, without the line ending
%%   {exited, N}   it exited with status N
%%   unrelated     anything else, or part of a line longer than the port's
%%                 line limit (kept in the owner's process dictionary until
%%                 its end comes)
classify({Port, {data, {noeol, Part}}}, {child, Port, _}) ->
    Key = {coachd_child_partial, Port},
    put(Key, [Part | partial(Key)]),
    unrelated;
classify({Port, {data, {eol, Part}}}, {child, Port, _}) ->
    Key = {coachd_child_partial, Port},
    Line = iolist_to_binary(lists:reverse([Part | partial(Key)])),
    erase(Key),
    {line, Line};
classify({Port, {exit_status, Status}}, {child, Port, _}) ->
    erase({coachd_child_partial, Port}),
    {exited, Status};
classify(_, _) ->
    unrelated.

partial(Key) ->
    case get(Key) of
        undefined -> [];
        Parts -> Parts
    end.

%% Kill it and every process under it: each is stopped first, so it can't
%% start another while its children are found, then killed. Then its whole
%% process group: erl_child_setup makes each port's child a session and
%% group leader, so a child orphaned when its parent exited (the port's
%% stdin closing when the owner died, say) still goes. The port is closed
%% too.
kill_tree({child, Port, OsPid}) ->
    P = integer_to_list(OsPid),
    _ = os:cmd("kt() { kill -STOP \"$1\" 2>/dev/null; "
               "for c in $(pgrep -P \"$1\"); do kt \"$c\"; done; "
               "kill -KILL \"$1\" 2>/dev/null; }; kt " ++ P ++
               "; kill -KILL -- -" ++ P ++ " 2>/dev/null"),
    try port_close(Port) catch _:_ -> ok end,
    nil.
