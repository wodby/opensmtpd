#!/usr/bin/env bash

set -e

if [[ -n "${DEBUG}" ]]; then
    set -x
fi

name=$1
image=$2

# The image revision must contain the exact package selected for this release.
package_pin="$(cat "$(dirname "$0")/../.opensmtpd-package")"
echo -n "Checking OpenSMTPD package revision... "
docker run --rm --entrypoint=apk "${image}" info -v | grep -xF "opensmtpd-${package_pin}" >/dev/null
echo "OK"

echo -n "Checking smtpd and smtpq IDs... "
docker run --rm --entrypoint=id "${image}" smtpd | grep -q '^uid=100(smtpd) gid=101(smtpd)'
docker run --rm --entrypoint=id "${image}" smtpq | grep -q '^uid=101(smtpq) gid=102(smtpq)'
echo "OK"

shifted_name="${name}-shifted-spool"
shifted_volume="${shifted_name}"

cleanup() {
	docker rm -vf "${name}" "${shifted_name}" > /dev/null 2>&1 || true
	docker volume rm -f "${shifted_volume}" > /dev/null 2>&1 || true
}
trap cleanup EXIT

cid="$(docker run -d --name "${name}" "${image}")"

opensmtpd() {
	docker run --rm -i --link "${name}" "${image}" "${@}"
}

echo -n "Waiting for OpenSMTPD to start... "
opensmtpd make check-ready host="${name}" max_try=10
echo "OK"

echo -n "Checking OpenSMTPD version... "
opensmtpd smtpd -h 2>&1 | grep -q "OpenSMTPD 7.*"
echo "OK"

echo -n "Validating OpenSMTPD config... "
opensmtpd smtpd -n 2>&1 | grep -q "configuration OK"
echo "OK"

# 7-r21 and 7-r22 gave smtpd and smtpq IDs shifted by one (smtpq 102:103).
# A spool written by those images must still start.
echo -n "Checking OpenSMTPD starts with a spool owned by shifted IDs... "
docker volume create "${shifted_volume}" > /dev/null
docker run --rm --entrypoint=sh -v "${shifted_volume}:/var/spool/smtpd" "${image}" -c '
	set -e
	cd /var/spool/smtpd
	mkdir -p queue/01 purge incoming temporary corrupt offline
	touch queue/01/message offline/message
	chown -R 102:0 queue purge incoming temporary corrupt
	chmod 700 queue purge incoming temporary corrupt
	chown -R 0:103 offline
	chmod 770 offline
'
docker run -d --name "${shifted_name}" -v "${shifted_volume}:/var/spool/smtpd" "${image}" > /dev/null
docker run --rm -i --link "${shifted_name}" "${image}" make check-ready host="${shifted_name}" max_try=10 > /dev/null
docker exec "${shifted_name}" sh -c '
	test "$(stat -c %U queue/01/message)" = smtpq
	test "$(stat -c %G offline)" = smtpq
	test "$(stat -c %G offline/message)" = smtpq
	test "$(stat -c %a offline)" = 770
'
echo "OK"
