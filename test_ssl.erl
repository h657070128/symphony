-module(test_ssl).
-export([main/0]).

main() ->
    ssl:start(),
    io:format("Testing TLS to api.linear.app:443~n"),

    %% Test 1: verify_none (skip cert verification)
    io:format("Test 1: verify_none... "),
    case ssl:connect("api.linear.app", 443,
                     [{verify, verify_none},
                      {server_name_indication, "api.linear.app"}],
                     10000) of
        {ok, S1} ->
            {ok, Info1} = ssl:connection_information(S1, [protocol]),
            io:format("OK ~p~n", [Info1]),
            ssl:close(S1);
        {error, R1} ->
            io:format("FAIL: ~p~n", [R1])
    end,

    %% Test 2: verify_none + force TLS 1.2
    io:format("Test 2: verify_none + TLS 1.2... "),
    case ssl:connect("api.linear.app", 443,
                     [{verify, verify_none},
                      {server_name_indication, "api.linear.app"},
                      {versions, ['tlsv1.2']}],
                     10000) of
        {ok, S2} ->
            {ok, Info2} = ssl:connection_information(S2, [protocol]),
            io:format("OK ~p~n", [Info2]),
            ssl:close(S2);
        {error, R2} ->
            io:format("FAIL: ~p~n", [R2])
    end,

    %% Test 3: with system CA certs
    io:format("Test 3: with cacertfile... "),
    case ssl:connect("api.linear.app", 443,
                     [{verify, verify_peer},
                      {cacertfile, "/etc/ssl/certs/ca-certificates.crt"},
                      {server_name_indication, "api.linear.app"}],
                     10000) of
        {ok, S3} ->
            {ok, Info3} = ssl:connection_information(S3, [protocol]),
            io:format("OK ~p~n", [Info3]),
            ssl:close(S3);
        {error, R3} ->
            io:format("FAIL: ~p~n", [R3])
    end,

    halt().
