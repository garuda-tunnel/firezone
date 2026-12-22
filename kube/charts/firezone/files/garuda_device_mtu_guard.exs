# Run by the `device-mtu-guard` initContainer: `firezone eval <this file>`.
# Installs a Postgres trigger that refuses a device whose own MTU
# (use_default_mtu = false) is empty or above the site ceiling, and normalizes
# such existing rows. Deliberate workaround; why it is a database trigger, the
# lifecycle and the removal SQL are in docs/workarounds.md. Rows on the default
# MTU are never touched; a lower explicit MTU is allowed.
#
# Dollar quoting uses a named tag: the file is a container arg, and Kubernetes
# turns a doubled dollar sign in args into a single one.
#
# The ceiling is bound to an integer first, so the only thing interpolated
# into the DDL below (Postgres takes no bind parameters in DDL) is a number.
ceiling = "GARUDA_DEVICE_MTU_CEILING" |> System.fetch_env!() |> String.to_integer()

# `devices` must exist on a fresh database before the trigger can attach.
FzHttp.Release.migrate()

statements = [
  """
  CREATE OR REPLACE FUNCTION garuda_guard_device_mtu() RETURNS trigger
  LANGUAGE plpgsql AS $guard$
  BEGIN
    IF NEW.use_default_mtu IS FALSE AND (NEW.mtu IS NULL OR NEW.mtu > #{ceiling}) THEN
      RAISE EXCEPTION 'device MTU % is not allowed: the site MTU is %',
        COALESCE(NEW.mtu::text, '(empty)'), #{ceiling}
        USING ERRCODE = 'check_violation',
              HINT = 'Use the default MTU, or set an MTU of at most #{ceiling}.';
    END IF;
    RETURN NEW;
  END
  $guard$
  """,
  """
  CREATE OR REPLACE TRIGGER garuda_guard_device_mtu
  BEFORE INSERT OR UPDATE ON devices
  FOR EACH ROW EXECUTE FUNCTION garuda_guard_device_mtu()
  """,
  # Normalize rows that predate the guard (or a previous, higher ceiling). Runs
  # after the trigger exists and sets a compliant value, so the guard accepts it.
  """
  UPDATE devices SET mtu = #{ceiling}
  WHERE use_default_mtu IS FALSE AND (mtu IS NULL OR mtu > #{ceiling})
  """
]

{:ok, _, _} =
  Ecto.Migrator.with_repo(FzHttp.Repo, fn repo ->
    Enum.each(statements, &Ecto.Adapters.SQL.query!(repo, &1))
  end)
