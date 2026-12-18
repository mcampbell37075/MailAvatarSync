"""Regression tests execute the production AppleScript, not a Python port."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import shutil
import subprocess
import sys

import pytest


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "MailAvatarSync.applescript"
DRIVER = ROOT / "tests" / "driver.applescript"


def run_command(*args, check=True):
    result = subprocess.run(
        [str(arg) for arg in args],
        capture_output=True,
        text=True,
        timeout=60,
        check=False,
    )
    if check and result.returncode:
        pytest.fail(f"{args[0]} failed ({result.returncode}):\n{result.stderr}\n{result.stdout}")
    return result


def test_test_assets_present():
    assert SOURCE.is_file() and DRIVER.is_file()


@pytest.fixture(scope="session")
def apple_script(tmp_path_factory):
    if sys.platform != "darwin":
        pytest.skip("AppleScript execution requires macOS")
    for tool in ("osacompile", "osascript"):
        assert shutil.which(tool), f"Missing macOS tool: {tool}"

    directory = tmp_path_factory.mktemp("applescript")
    production = directory / "production.scpt"
    # Compile the complete shipped script as well as the instrumented driver.
    run_command("/usr/bin/osacompile", "-o", production, SOURCE)
    joined = directory / "harness.applescript"
    joined.write_text(
        SOURCE.read_text(encoding="utf-8") + "\n" + DRIVER.read_text(encoding="utf-8"),
        encoding="utf-8",
    )
    compiled = directory / "harness.scpt"
    run_command("/usr/bin/osacompile", "-o", compiled, joined)

    def execute(*args, check=True):
        result = run_command("/usr/bin/osascript", compiled, *args, check=check)
        if check:
            return result.stdout.rstrip("\n")
        return result

    return execute


@pytest.mark.parametrize(("operation", "value", "expected"), [
    ("email", "Example Alerts <alerts@example.com>", "alerts@example.com"),
    ("email", "alerts@example.com", "alerts@example.com"),
    ("name", "Example Alerts <alerts@example.com>", "Example Alerts"),
    ("domain", "hello@TM.EXAMPLE.COM", "example.com"),
    ("domain", "alerts@news.example.co.uk", "example.co.uk"),
    ("domain", "invalid", ""),
    ("normalize", "alerts@example.com", "alerts@example.com"),
    ("normalize", "alerts_at_mail_example_com_abc_def@icloud.com", "alerts@mail.example.com"),
    ("normalize", "alerts_at_example_com_abc_def@icloud.com", "alerts@example.com"),
    ("normalize", "random@icloud.com", "random@icloud.com"),
    ("company-domain", "alerts@notify.example.com", "example.com"),
    ("company-domain", "alerts@notify.example.co.uk", "example.co.uk"),
    ("company-domain", "hello@foo.example.de", "foo.example.de"),
    ("company-domain", "hello@gmail.com", ""),
    ("company-domain", "hello@icloud.com", ""),
    ("company-domain", "hello@privaterelay.appleid.com", ""),
    ("company-domain", "hello@private.icloud.com", ""),
    ("company-domain", "hello@tenant.onmicrosoft.com", ""),
    ("company-domain", "hello@project.github.io", ""),
    ("company-domain", "not-an-email", ""),
])
def test_address_helpers(apple_script, operation, value, expected):
    assert apple_script(operation, value) == expected


RELAY = "noreply_at_tm_example_com_opaque123_hash456@privaterelay.appleid.com"
OPAQUE = "opaque123@privaterelay.appleid.com"


@pytest.mark.parametrize(("sender", "reply", "expected"), [
    (OPAQUE, RELAY, "relay-lookup@tm.example.com"),
    (RELAY, RELAY, "relay-lookup@tm.example.com"),
    (OPAQUE, f"<{RELAY}>", "relay-lookup@tm.example.com"),
    (OPAQUE.replace("privaterelay.appleid.com", "private.icloud.com"),
     RELAY.replace("privaterelay.appleid.com", "private.icloud.com"),
     "relay-lookup@tm.example.com"),
    (OPAQUE, "", ""),
    (OPAQUE, RELAY.replace("opaque123", "different"), ""),
    (OPAQUE, RELAY.replace("privaterelay.appleid.com", "private.icloud.com"), ""),
    (OPAQUE, "noreply_at_gmail_com_opaque123_hash456@privaterelay.appleid.com", ""),
    (OPAQUE, "noreply_at_bad!_com_opaque123_hash456@privaterelay.appleid.com", ""),
])
def test_private_relay(apple_script, sender, reply, expected):
    assert apple_script("relay", sender, reply) == expected


def test_relay_lookup_never_becomes_contact_identity(apple_script):
    assert apple_script("identity", "relay-lookup@tm.example.com", RELAY, "true") == RELAY + "|"


def test_company_lookup_identity(apple_script):
    assert apple_script("identity", "alerts@notify.example.com",
                        "alerts@notify.example.com", "false") == "alerts@notify.example.com|example.com"


@pytest.mark.parametrize(("lookup", "original", "domain", "rows", "expected"), [
    ("new@example.com", "new@example.com", "example.com", [], "none"),
    ("new@example.com", "new@example.com", "example.com",
     ["a|company|old@example.com"], "a"),
    ("new@notify.example.com", "new@notify.example.com", "example.com",
     ["a|company|old@example.com"], "a"),
    ("new@example.com", "new@example.com", "example.com",
     ["a|person|old@example.com"], "none"),
    ("new@example.com", "new@example.com", "example.com",
     ["a|company|old@example.com", "b|company|other@example.com"], "ambiguous"),
    ("new@example.com", "new@example.com", "example.com",
     ["a|company|new@example.com", "b|company|other@example.com"], "a"),
    ("new@example.com", "new@example.com", "example.com",
     ["a|company|new@example.com", "b|person|new@example.com"], "ambiguous"),
    ("new@example.com", "new@example.com", "example.com",
     ["a|company|other@unrelated.com"], "none"),
    ("new@example.com", "new@example.com", "example.com",
     ["a|company|old@example.com,other@example.com"], "a"),
    ("new@example.com", "new@example.com", "example.com",
     ["a|company|old@EXAMPLE.COM"], "a"),
    ("new@example.com", "alias@icloud.com", "example.com",
     ["a|company|alias@icloud.com"], "a"),
    ("new@example.com", "alias@icloud.com", "example.com",
     ["a|company|new@example.com,alias@icloud.com"], "a"),
    ("new@example.com", "alias@icloud.com", "example.com",
     ["a|company|new@example.com", "b|company|alias@icloud.com"], "ambiguous"),
    ("new@gmail.com", "new@gmail.com", "",
     ["a|company|old@gmail.com"], "none"),
    (RELAY, RELAY, "", ["a|company|" + OPAQUE], "none"),
    (RELAY, RELAY, "", ["a|company|" + RELAY], "a"),
])
def test_contact_selection(apple_script, lookup, original, domain, rows, expected):
    assert apple_script("match", lookup, original, domain, *rows) == expected


def test_misaligned_snapshot_is_not_no_match(apple_script):
    result = apple_script("match-error", "new@example.com", "new@example.com",
                          "example.com", check=False)
    assert result.returncode != 0
    assert "Invalid Contacts snapshot: misaligned columns" in result.stderr


@pytest.mark.parametrize("variant", ["flat", "bad-flag", "missing-id", "column-count"])
def test_invalid_snapshot_fails_closed(apple_script, variant):
    result = apple_script("snapshot-invalid", variant, check=False)
    assert result.returncode != 0
    assert "Invalid Contacts snapshot" in result.stderr


def test_contact_with_no_email_does_not_block_matching(apple_script):
    assert apple_script("snapshot-missing-email") == "b"


def test_company_snapshot_at_realistic_size(apple_script):
    rows = [f"card{i}|company|alerts@example{i}.com" for i in range(1025)]
    rows.append("target|company|old@example.com")
    assert apple_script("match", "new@example.com", "new@example.com", "example.com", *rows) == "target"


def test_exact_match_after_ambiguous_domain_candidates(apple_script):
    rows = ["a|company|old@example.com", "b|company|other@example.com",
            "c|person|new@example.com"]
    assert apple_script("match", "new@example.com", "new@example.com", "example.com", *rows) == "c"


def test_email_match_is_not_a_substring(apple_script):
    assert apple_script("match", "new@gmail.com", "new@gmail.com", "",
                        "a|person|notnew@gmail.com") == "none"


@pytest.mark.parametrize(("lookup", "original", "existing", "expected"), [
    ("new@example.com", "new@example.com", ["old@example.com"], "new@example.com"),
    ("new@example.com", "new@example.com", ["new@example.com"], ""),
    ("new@example.com", "alias@icloud.com", [], "new@example.com|alias@icloud.com"),
    ("new@example.com", "alias@icloud.com", ["new@example.com"], "alias@icloud.com"),
    ("new@example.com", "alias@icloud.com", ["alias@icloud.com"], "new@example.com"),
    ("new@example.com", "alias@icloud.com", ["new@example.com", "alias@icloud.com"], ""),
    (RELAY, RELAY, [RELAY], ""),
])
def test_email_alias_plan(apple_script, lookup, original, existing, expected):
    assert apple_script("aliases", lookup, original, *existing) == expected


def test_company_repeated_sender_regression(apple_script):
    # Simulate persistence with fixture data: the actual selection and alias
    # handlers are executed for each message; Contacts writes remain manual.
    rows = []
    for address in ("alerts@example.com", "statements@notify.example.com", "alerts@example.com"):
        domain = apple_script("company-domain", address)
        selected = apple_script("match", address, address, domain, *rows)
        if selected == "none":
            rows.append("a|company|" + address)
        else:
            assert selected == "a"
            existing = rows[0].split("|")[2].split(",")
            new_alias = apple_script("aliases", address, address, *existing)
            if new_alias:
                rows[0] += "," + new_alias
    assert rows == ["a|company|alerts@example.com,statements@notify.example.com"]


def test_lock_contention_and_release(apple_script, tmp_path):
    lock = tmp_path / "isolated.lock"
    with ThreadPoolExecutor(max_workers=4) as workers:
        results = list(workers.map(lambda _: apple_script("lock-acquire", lock, "1"), range(4)))
    assert results.count(str(lock)) == 1
    assert results.count("") == 3
    assert lock.is_dir()
    # A losing attempt must not remove an existing lock.
    assert apple_script("lock-acquire", lock, "2") == ""
    assert lock.is_dir()
    assert apple_script("lock-release", lock) == "released"
    assert not lock.exists()
    assert apple_script("lock-acquire", lock, "1") == str(lock)
    apple_script("lock-release", lock)
    assert not lock.exists()


def test_lock_non_directory_error(apple_script, tmp_path):
    lock = tmp_path / "existing-file"
    lock.write_text("untouched", encoding="utf-8")
    result = apple_script("lock-acquire", lock, "1", check=False)
    assert result.returncode != 0
    assert lock.read_text(encoding="utf-8") == "untouched"
