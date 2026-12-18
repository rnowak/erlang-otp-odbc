-module(odbc_locale_SUITE).

-include_lib("common_test/include/ct.hrl").
-include_lib("stdlib/include/assert.hrl").

-export([
    suite/0,
    groups/0,
    all/0,
    init_per_suite/1,
    end_per_suite/1,
    init_per_group/2,
    end_per_group/2,
    init_per_testcase/2,
    end_per_testcase/2
]).

-export([
    narrow_latin1_roundtrip/1,
    narrow_latin1_roundtrip_requires_locale/1,
    wide_character_roundtrip/1
]).

-define(TEST_STRING, "Kära Östanå $Ärånö!").
-define(LATIN1_VALUE,
    unicode:characters_to_binary(?TEST_STRING, unicode, latin1)).
-define(UTF8_VALUE,
    unicode:characters_to_binary(?TEST_STRING, unicode, utf8)).
-define(UTF16LE_VALUE,
    unicode:characters_to_binary(?TEST_STRING, unicode, {utf16, little})).

suite() ->
    [{timetrap, {minutes, 5}}].

groups() ->
    [
        {mssql_configured, [], [
            narrow_latin1_roundtrip,
            wide_character_roundtrip
        ]},
        {mssql_unconfigured, [], [
            narrow_latin1_roundtrip_requires_locale
        ]},
        {postgres_configured, [], [
            narrow_latin1_roundtrip,
            wide_character_roundtrip
        ]},
        {postgres_unconfigured, [], [
            narrow_latin1_roundtrip_requires_locale
        ]}
    ].

all() ->
    [
        {group, mssql_configured},
        {group, mssql_unconfigured},
        {group, postgres_configured},
        {group, postgres_unconfigured}
    ].

init_per_suite(Config) ->
    application:ensure_all_started(odbc),
    Config.

end_per_suite(_Config) ->
    application:stop(odbc),
    ok.

init_per_group(Group, Config) when Group =:= mssql_configured;
                                   Group =:= mssql_unconfigured ->
    init_database(mssql, Config);
init_per_group(Group, Config) when Group =:= postgres_configured;
                                   Group =:= postgres_unconfigured ->
    init_database(postgres, Config).

end_per_group(_, _Config) ->
    ok.

init_per_testcase(_, Config) ->
    {ok, Conn} = odbc:connect(?config(connstr, Config), odbc_opts()),
    [{conn, Conn} | Config].

end_per_testcase(_, Config) ->
    catch odbc:disconnect(?config(conn, Config)),
    ok.

narrow_latin1_roundtrip(Config) ->
    Conn = ?config(conn, Config),
    Table = unique_table("locale_narrow"),
    try
        {updated, _} = odbc:sql_query(Conn, create_narrow_table(Table, Config)),
        {updated, _} = odbc:param_query(
            Conn,
            "INSERT INTO " ++ Table ++ " (field) VALUES (?)",
            [{{sql_varchar, 32}, [?LATIN1_VALUE]}]
        ),
        ?assertEqual(?LATIN1_VALUE, selected_value(
            odbc:sql_query(Conn, "SELECT field FROM " ++ Table)
        )),
        assert_database_value(Table, Config)
    after
        catch odbc:sql_query(Conn, "DROP TABLE " ++ Table)
    end.

narrow_latin1_roundtrip_requires_locale(Config) ->
    Conn = ?config(conn, Config),
    Table = unique_table("locale_missing"),
    try
        {updated, _} = odbc:sql_query(Conn, create_narrow_table(Table, Config)),
        Result = odbc:param_query(
            Conn,
            "INSERT INTO " ++ Table ++ " (field) VALUES (?)",
            [{{sql_varchar, 32}, [?LATIN1_VALUE]}]
        ),
        case Result of
            {error, _} ->
                ok;
            {updated, _} ->
                assert_database_value_is_not_correct(Table, Config);
            Other ->
                ct:fail("Unexpected insert result without Latin-1 locale: ~p", [Other])
        end
    after
        catch odbc:sql_query(Conn, "DROP TABLE " ++ Table)
    end.

wide_character_roundtrip(Config) ->
    Conn = ?config(conn, Config),
    Table = unique_table("locale_wide"),
    try
        {updated, _} = odbc:sql_query(Conn, create_wide_table(Table, Config)),
        {updated, _} = odbc:param_query(
            Conn,
            "INSERT INTO " ++ Table ++ " (field) VALUES (?)",
            [{{sql_wvarchar, 32}, [?UTF16LE_VALUE]}]
        ),
        Value = selected_value(odbc:sql_query(Conn, "SELECT field FROM " ++ Table)),
        assert_wide_result(Value, Config),
        assert_wide_database_value(Table, Config)
    after
        catch odbc:sql_query(Conn, "DROP TABLE " ++ Table)
    end.

init_database(mssql, Config) ->
    Driver = require_env("ODBC_TEST_MSSQL_DRIVER"),
    Server = require_env("ODBC_TEST_MSSQL_SERVER"),
    User = require_env("ODBC_TEST_MSSQL_USER"),
    Password = require_env("ODBC_TEST_MSSQL_PASSWORD"),
    ConnStr =
        "Driver=" ++ Driver ++
        ";Server=" ++ Server ++
        ";Database=master" ++
        ";TrustServerCertificate=yes" ++
        ";Uid=" ++ User ++
        ";Pwd=" ++ Password,
    await_database(mssql, ConnStr, Config);
init_database(postgres, Config) ->
    Driver = require_env("ODBC_TEST_PG_DRIVER"),
    Server = require_env("ODBC_TEST_PG_SERVER"),
    Port = require_env("ODBC_TEST_PG_PORT"),
    User = require_env("ODBC_TEST_PG_USER"),
    Password = require_env("ODBC_TEST_PG_PASSWORD"),
    Database = require_env("ODBC_TEST_PG_DATABASE"),
    ConnStr =
        "Driver=" ++ Driver ++
        ";Server=" ++ Server ++
        ";Port=" ++ Port ++
        ";Database=" ++ Database ++
        ";Uid=" ++ User ++
        ";Pwd=" ++ Password,
    await_database(postgres, ConnStr, Config).

await_database(Db, ConnStr, Config) ->
    case await_connection(ConnStr, 60) of
        ok -> [{db_type, Db}, {connstr, ConnStr} | Config];
        {error, Reason} -> {skip, Reason}
    end.

await_connection(_ConnStr, 0) ->
    {error, "Timed out waiting for database connection"};
await_connection(ConnStr, Attempts) ->
    case catch odbc:connect(ConnStr, [{timeout, 500}]) of
        {ok, Conn} ->
            catch odbc:disconnect(Conn),
            ok;
        _ ->
            timer:sleep(500),
            await_connection(ConnStr, Attempts - 1)
    end.

create_narrow_table(Table, Config) ->
    case db(Config) of
        mssql -> "CREATE TABLE " ++ Table ++ " (field varchar(32))";
        postgres -> "CREATE TABLE " ++ Table ++ " (field varchar(32))"
    end.

create_wide_table(Table, Config) ->
    case db(Config) of
        mssql -> "CREATE TABLE " ++ Table ++ " (field nvarchar(32))";
        postgres -> "CREATE TABLE " ++ Table ++ " (field varchar(32))"
    end.

assert_database_value(Table, Config) ->
    Conn = ?config(conn, Config),
    Result = odbc:sql_query(Conn, database_value_query(Table, Config)),
    case db(Config) of
        mssql ->
            ?assertEqual(
                [228, 19, utf16le("0x4be4726120d67374616ee52024c472e56ef621")],
                selected_row(Result)
            );
        postgres ->
            ?assertEqual(
                [228, 25, <<"4bc3a4726120c3967374616ec3a52024c38472c3a56ec3b621">>],
                selected_row(Result)
            )
    end.

assert_database_value_is_not_correct(Table, Config) ->
    Conn = ?config(conn, Config),
    Result = odbc:sql_query(Conn, database_value_query(Table, Config)),
    Expected =
        case db(Config) of
            mssql ->
                [228, 19, utf16le("0x4be4726120d67374616ee52024c472e56ef621")];
            postgres ->
                [228, 25, <<"4bc3a4726120c3967374616ec3a52024c38472c3a56ec3b621">>]
        end,
    ?assertNotEqual(Expected, selected_row(Result)).

assert_wide_database_value(Table, Config) ->
    Conn = ?config(conn, Config),
    Result = odbc:sql_query(Conn, database_value_query(Table, Config)),
    case db(Config) of
        mssql ->
            ?assertEqual(
                [
                    228,
                    38,
                    utf16le(
                        "0x4b00e400720061002000d6007300740061006e00e500"
                        "20002400c4007200e5006e00f6002100"
                    )
                ],
                selected_row(Result)
            );
        postgres ->
            ?assertEqual(
                [228, 25, <<"4bc3a4726120c3967374616ec3a52024c38472c3a56ec3b621">>],
                selected_row(Result)
            )
    end.

database_value_query(Table, Config) ->
    case db(Config) of
        mssql ->
            "SELECT UNICODE(SUBSTRING(field, 2, 1)), "
            "DATALENGTH(field), "
            "master.dbo.fn_varbintohexstr(CAST(field AS varbinary(max))) "
            "FROM " ++ Table;
        postgres ->
            "SELECT ascii(substring(field from 2 for 1)), "
            "octet_length(convert_to(field, 'UTF8')), "
            "encode(convert_to(field, 'UTF8'), 'hex') "
            "FROM " ++ Table
    end.

assert_wide_result(Value, Config) ->
    case db(Config) of
        mssql -> ?assertEqual(?UTF16LE_VALUE, Value);
        postgres ->
            ?assert(
                Value =:= ?LATIN1_VALUE orelse Value =:= ?UTF8_VALUE,
                {unexpected_postgres_wide_result, Value}
            )
    end.

selected_value(Result) ->
    [Value] = selected_row(Result),
    Value.

selected_row({selected, _Columns, [Row]}) ->
    Row.

unique_table(Prefix) ->
    Prefix ++ "_" ++ integer_to_list(erlang:unique_integer([positive])).

db(Config) ->
    ?config(db_type, Config).

odbc_opts() ->
    [
        {binary_strings, on},
        {tuple_row, off},
        {auto_commit, on},
        {timeout, 5000},
        {scrollable_cursors, off},
        {extended_errors, off}
    ].

require_env(Name) ->
    case os:getenv(Name) of
        false -> ct:fail("Required environment variable ~s not set", [Name]);
        Value -> Value
    end.

utf16le(Value) ->
    unicode:characters_to_binary(Value, unicode, {utf16, little}).
