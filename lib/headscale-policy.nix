{ lib }:

# Build a Headscale policy document from structured inputs. The consumer
# serializes the result (for example with builtins.toJSON) and points
# services.headscale.settings.policy.path at the generated file.
#
# `grants` is always emitted, even when empty: Headscale treats an omitted
# grants/acls section as "allow all", while an empty list means "deny all".
{
  groups ? { },
  tags ? { },
  hosts ? { },
  grants ? [ ],
  autoApprovers ? { },
  ssh ? [ ],
}:
{
  inherit groups hosts grants;
  tagOwners = tags;
}
// lib.optionalAttrs (autoApprovers != { }) { inherit autoApprovers; }
// lib.optionalAttrs (ssh != [ ]) { inherit ssh; }
