#!/usr/bin/env bash
# =============================================================================
# cleanup_lab1.sh - Remove all OpenStack resources created during LAB01
#
# Resources removed (for both the "horizon-" and "cli-" prefixes):
#   floating IPs -> VMs -> keypairs -> security groups
#   -> router interfaces / gateway -> routers -> networks (and their subnets)
#
# Usage:
#   chmod +x cleanup_lab1.sh
#   ./cleanup_lab1.sh
#
# The script is idempotent: missing resources are skipped, so it can be
# re-run safely if a previous run was interrupted.
# =============================================================================

set -u

# Resource name prefixes used in LAB01
PREFIXES=("horizon" "cli")

# Set to "yes" to also delete the local private key files on this host
DELETE_LOCAL_KEYS="no"
LOCAL_KEY_FILES=("$HOME/cli-keypair.pem" "$HOME/cle-openstack.pem" "$HOME/horizon-key.pem")

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------
info()  { echo -e "\e[34m[INFO]\e[0m  $*"; }
ok()    { echo -e "\e[32m[OK]\e[0m    $*"; }
skip()  { echo -e "\e[33m[SKIP]\e[0m  $*"; }

# Return 0 if the given OpenStack resource exists, e.g. exists server cli-vm
exists() { openstack "$1" show "$2" >/dev/null 2>&1; }

# -----------------------------------------------------------------------------
# 0. Load OpenStack credentials if they are not already in the environment
# -----------------------------------------------------------------------------
if [ -z "${OS_AUTH_URL:-}" ]; then
    info "Loading admin credentials from ~/devstack/openrc"
    # openrc is not written for 'set -u', so relax it while sourcing
    set +u
    source ~/devstack/openrc admin admin >/dev/null
    set -u
fi

if ! openstack token issue >/dev/null 2>&1; then
    echo "ERROR: cannot authenticate against Keystone. Is DevStack running?"
    exit 1
fi

for p in "${PREFIXES[@]}"; do
    VM="${p}-vm"
    NET="${p}-network"
    SUBNET="${p}-subnet"
    ROUTER="${p}-router"
    SG="${p}-sg"
    KEY="${p}-keypair"

    echo
    info "===== Cleaning resources with prefix '${p}' ====="

    # -------------------------------------------------------------------------
    # 1. Floating IPs attached to the VM, then the VM itself
    # -------------------------------------------------------------------------
    if exists server "$VM"; then
        # Find every port of the VM and release the floating IPs bound to it
        for port in $(openstack port list --server "$VM" -f value -c ID); do
            for fip in $(openstack floating ip list --port "$port" -f value -c ID); do
                openstack floating ip delete "$fip" && ok "Floating IP $fip released"
            done
        done
        # --wait blocks until Nova has fully removed the instance
        openstack server delete --wait "$VM" && ok "Server $VM deleted"
    else
        skip "Server $VM not found"
    fi

    # -------------------------------------------------------------------------
    # 2. Keypair
    # -------------------------------------------------------------------------
    if exists keypair "$KEY"; then
        openstack keypair delete "$KEY" && ok "Keypair $KEY deleted"
    else
        skip "Keypair $KEY not found"
    fi

    # -------------------------------------------------------------------------
    # 3. Security group (must be done after the VM that uses it is gone)
    # -------------------------------------------------------------------------
    if exists "security group" "$SG"; then
        openstack security group delete "$SG" && ok "Security group $SG deleted"
    else
        skip "Security group $SG not found"
    fi

    # -------------------------------------------------------------------------
    # 4. Router: detach the private subnet, clear the external gateway, delete
    # -------------------------------------------------------------------------
    if exists router "$ROUTER"; then
        if exists subnet "$SUBNET"; then
            openstack router remove subnet "$ROUTER" "$SUBNET" 2>/dev/null \
                && ok "Interface $SUBNET removed from $ROUTER"
        fi
        openstack router unset --external-gateway "$ROUTER" \
            && ok "External gateway cleared on $ROUTER"
        openstack router delete "$ROUTER" && ok "Router $ROUTER deleted"
    else
        skip "Router $ROUTER not found"
    fi

    # -------------------------------------------------------------------------
    # 5. Network (deleting a network also deletes its subnets)
    # -------------------------------------------------------------------------
    if exists network "$NET"; then
        openstack network delete "$NET" && ok "Network $NET (and $SUBNET) deleted"
    else
        skip "Network $NET not found"
    fi
done

# -----------------------------------------------------------------------------
# 6. Floating IPs allocated to the project but never associated
#    (e.g. allocated in Horizon and forgotten). Only the current project
#    is affected, not other projects.
# -----------------------------------------------------------------------------
echo
info "===== Releasing unassociated floating IPs ====="
FREE_FIPS=$(openstack floating ip list --status DOWN -f value -c ID)
if [ -n "$FREE_FIPS" ]; then
    for fip in $FREE_FIPS; do
        openstack floating ip delete "$fip" && ok "Floating IP $fip released"
    done
else
    skip "No unassociated floating IP"
fi

# -----------------------------------------------------------------------------
# 7. Optional: local private key files
# -----------------------------------------------------------------------------
if [ "$DELETE_LOCAL_KEYS" = "yes" ]; then
    echo
    info "===== Removing local key files ====="
    for f in "${LOCAL_KEY_FILES[@]}"; do
        [ -f "$f" ] && rm -f "$f" && ok "Removed $f"
    done
fi

# -----------------------------------------------------------------------------
# 8. Final check: show what is left
# -----------------------------------------------------------------------------
echo
info "===== Remaining resources ====="
openstack server list
openstack network list
openstack router list
openstack floating ip list
echo
ok "LAB01 cleanup finished."