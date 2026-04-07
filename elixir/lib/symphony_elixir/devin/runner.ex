defmodule SymphonyElixir.Devin.Runner do
  @moduledoc """
  Adapter for running Devin CLI as the agent backend.
  Devin CLI runs in print mode (-p) for non-interactive execution.
  Each turn spawns a separate `devin -p --prompt-file <file>` process.
  """

  require Logger
  alias SymphonyElixir.{Config, PathSafety}

  @port_line_bytes 1_048_576

  @type session :: %{
          workspace: Path.t(),
          worker_host: String.t() | nil,
          metadata: map(),
          thread_id: String.t()
        }

  @spec start_session(Path.t(), keyword()) :: {:ok, session()} | {:error, term()}
  def start_session(workspace, opts \\ []) do
    worker_host = Keyword.get(opts, :worker_host)

    with {:ok, expanded_workspace} <- validate_workspace(workspace, worker_host) do
      {:ok,
       %{
         workspace: expanded_workspace,
         worker_host: worker_host,
         metadata: %{},
         thread_id: generate_thread_id()
       }}
    end
  end

  @spec run_turn(session(), String.t(), map(), keyword()) :: {:ok, map()} | {:error, term()}
  def run_turn(session, prompt, issue, opts \\ []) do
    on_message = Keyword.get(opts, :on_message, fn _ -> :ok end)
    turn_id = "turn-#{System.unique_integer([:positive])}"
    session_id = "#{session.thread_id}-#{turn_id}"

    Logger.info("Devin session started for #{issue_context(issue)} session_id=#{session_id}")

    emit_message(
      on_message,
      :session_started,
      %{session_id: session_id, thread_id: session.thread_id, turn_id: turn_id},
      session.metadata
    )

    prompt_file = Path.join(System.tmp_dir!(), "symphony_devin_prompt_#{session.thread_id}.md")
    File.write!(prompt_file, prompt)

    try do
      case run_devin_process(session.workspace, prompt_file, on_message, session.metadata) do
        :ok ->
          Logger.info("Devin session completed for #{issue_context(issue)} session_id=#{session_id}")

          {:ok,
           %{
             result: :turn_completed,
             session_id: session_id,
             thread_id: session.thread_id,
             turn_id: turn_id
           }}

        {:error, reason} ->
          Logger.warning(
            "Devin session ended with error for #{issue_context(issue)} session_id=#{session_id}: #{inspect(reason)}"
          )

          emit_message(
            on_message,
            :turn_ended_with_error,
            %{session_id: session_id, reason: reason},
            session.metadata
          )

          {:error, reason}
      end
    after
      File.rm(prompt_file)
    end
  end

  @spec stop_session(session()) :: :ok
  def stop_session(_session), do: :ok

  defp run_devin_process(workspace, prompt_file, on_message, metadata) do
    executable = System.find_executable("bash")

    if is_nil(executable) do
      {:error, :bash_not_found}
    else
      devin_command = build_devin_command(prompt_file)
      Logger.debug("Devin command: #{devin_command}")

      port =
        Port.open(
          {:spawn_executable, String.to_charlist(executable)},
          [
            :binary,
            :exit_status,
            :stderr_to_stdout,
            args: [~c"-lc", String.to_charlist(devin_command)],
            cd: String.to_charlist(workspace),
            line: @port_line_bytes
          ]
        )

      collect_output(port, on_message, metadata, "")
    end
  end

  defp build_devin_command(prompt_file) do
    base_command = Config.settings!().codex.command
    "#{base_command} --prompt-file #{shell_escape(prompt_file)}"
  end

  defp collect_output(port, on_message, metadata, pending) do
    timeout_ms = Config.settings!().codex.turn_timeout_ms

    receive do
      {^port, {:data, {:eol, chunk}}} ->
        line = pending <> to_string(chunk)
        log_devin_output(line)

        emit_message(
          on_message,
          :notification,
          %{payload: %{"output" => line}, raw: line},
          metadata
        )

        collect_output(port, on_message, metadata, "")

      {^port, {:data, {:noeol, chunk}}} ->
        collect_output(port, on_message, metadata, pending <> to_string(chunk))

      {^port, {:exit_status, 0}} ->
        :ok

      {^port, {:exit_status, status}} ->
        {:error, {:devin_exit, status}}
    after
      timeout_ms ->
        stop_port(port)
        {:error, :turn_timeout}
    end
  end

  defp log_devin_output(line) do
    trimmed = String.trim(line)

    if trimmed != "" do
      truncated = String.slice(trimmed, 0, 1000)

      if String.match?(truncated, ~r/\b(error|warn|warning|failed|fatal|panic|exception)\b/i) do
        Logger.warning("Devin output: #{truncated}")
      else
        Logger.debug("Devin output: #{truncated}")
      end
    end
  end

  defp validate_workspace(workspace, nil) when is_binary(workspace) do
    expanded = Path.expand(workspace)
    expanded_root = Path.expand(Config.settings!().workspace.root)

    with {:ok, canonical} <- PathSafety.canonicalize(expanded),
         {:ok, canonical_root} <- PathSafety.canonicalize(expanded_root) do
      canonical_root_prefix = canonical_root <> "/"

      cond do
        canonical == canonical_root ->
          {:error, {:invalid_workspace_cwd, :workspace_root, canonical}}

        String.starts_with?(canonical <> "/", canonical_root_prefix) ->
          {:ok, canonical}

        true ->
          {:error, {:invalid_workspace_cwd, :outside_workspace_root, canonical, canonical_root}}
      end
    else
      {:error, {:path_canonicalize_failed, path, reason}} ->
        {:error, {:invalid_workspace_cwd, :path_unreadable, path, reason}}
    end
  end

  defp validate_workspace(workspace, worker_host)
       when is_binary(workspace) and is_binary(worker_host) do
    cond do
      String.trim(workspace) == "" ->
        {:error, {:invalid_workspace_cwd, :empty_remote_workspace, worker_host}}

      String.contains?(workspace, ["\n", "\r", <<0>>]) ->
        {:error, {:invalid_workspace_cwd, :invalid_remote_workspace, worker_host, workspace}}

      true ->
        {:ok, workspace}
    end
  end

  defp generate_thread_id do
    "devin-#{:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)}"
  end

  defp issue_context(%{id: issue_id, identifier: identifier}) do
    "issue_id=#{issue_id} issue_identifier=#{identifier}"
  end

  defp emit_message(on_message, event, details, metadata) when is_function(on_message, 1) do
    message =
      metadata
      |> Map.merge(details)
      |> Map.put(:event, event)
      |> Map.put(:timestamp, DateTime.utc_now())

    on_message.(message)
  end

  defp shell_escape(value) when is_binary(value) do
    "'" <> String.replace(value, "'", "'\"'\"'") <> "'"
  end

  defp stop_port(port) when is_port(port) do
    case :erlang.port_info(port) do
      :undefined ->
        :ok

      _ ->
        try do
          Port.close(port)
          :ok
        rescue
          ArgumentError -> :ok
        end
    end
  end
end
