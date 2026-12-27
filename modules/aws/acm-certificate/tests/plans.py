"""What the module does to a certificate that already exists, planned with the real provider by check:plans.

A change that replaces the certificate leaves the plan without the name of its validation records, and the
provider would replace them too. A record that is replaced can end up missing from the zone (see ignore_changes
in main.tf), so these cases expect an update.
"""

ARN = "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555"
CERTIFICATE, WAIT = "aws_acm_certificate.this", "aws_acm_certificate_validation.this"


def record(domain):
    return f'aws_route53_record.validation["{domain}"]'


def issued(*names):
    """An issued certificate, with its records and the wait. The first name is domain_name."""
    domains = sorted({name.removeprefix("*.") for name in names})
    certificate = {
        "sensitive_attributes": ["private_key"],
        "id": ARN,
        "arn": ARN,
        "certificate_authority_arn": "",
        "certificate_body": None,
        "certificate_chain": None,
        "domain_name": names[0],
        "domain_validation_options": [
            {
                "domain_name": name,
                "resource_record_name": f"_x.{name.removeprefix('*.')}.",
                "resource_record_type": "CNAME",
                "resource_record_value": "_x.acm-validations.aws.",
            }
            for name in names
        ],
        "early_renewal_duration": "",
        "key_algorithm": "RSA_2048",
        "not_after": "2027-06-01T00:00:00Z",
        "not_before": "2026-12-01T00:00:00Z",
        "options": [{"certificate_transparency_logging_preference": "ENABLED", "export": "DISABLED"}],
        "pending_renewal": False,
        "private_key": None,
        "region": "ca-central-1",
        "renewal_eligibility": "ELIGIBLE",
        "renewal_summary": [],
        "status": "ISSUED",
        # AWS returns the first name among the others.
        "subject_alternative_names": sorted(names),
        "tags": {},
        "tags_all": {},
        "type": "AMAZON_ISSUED",
        "validation_emails": [],
        "validation_method": "DNS",
        "validation_option": [],
    }
    records = {
        record(domain): {
            "schema_version": 2,
            "id": f"Z1__x.{domain}._CNAME",
            "alias": [],
            "allow_overwrite": True,
            "cidr_routing_policy": [],
            "failover_routing_policy": [],
            "fqdn": f"_x.{domain}",
            "geolocation_routing_policy": [],
            "geoproximity_routing_policy": [],
            "health_check_id": "",
            "latency_routing_policy": [],
            "multivalue_answer_routing_policy": False,
            "name": f"_x.{domain}",
            "records": ["_x.acm-validations.aws."],
            "set_identifier": "",
            "timeouts": None,
            "ttl": 60,
            "type": "CNAME",
            "weighted_routing_policy": [],
            "zone_id": "Z1",
        }
        for domain in domains
    }
    wait = {
        "id": "2026-12-01 00:00:00 +0000 UTC",
        "certificate_arn": ARN,
        "region": "ca-central-1",
        "timeouts": {"create": "30m"},
        "validation_record_fqdns": [f"_x.{domain}" for domain in domains],
    }
    return {CERTIFICATE: certificate, WAIT: wait, **records}


def call(*names, zones='"example.com" = "Z1"', more=""):
    first, *others = (f'"{name}"' for name in names)
    return f"domain_name = {first}\nsubject_alternative_names = [{', '.join(others)}]\nzone_ids = {{ {zones} }}\n{more}"


NAMES = ("example.com", "*.example.com", "www.example.com")
BEFORE = issued(*NAMES)
OTHER_CERTIFICATE = {CERTIFICATE: "create_then_delete", WAIT: "replace"}
SAME_RECORDS = {record("example.com"): "update", record("www.example.com"): "update"}

CASES = {
    "unchanged": case(call(*NAMES), BEFORE),
    "one_name_unchanged": case(call("example.com"), issued("example.com")),
    "name_added": case(
        call(*NAMES, "app.example.com"), BEFORE, OTHER_CERTIFICATE | SAME_RECORDS | {record("app.example.com"): "create"}
    ),
    "name_removed": case(
        call("example.com", "*.example.com"),
        BEFORE,
        OTHER_CERTIFICATE | {record("example.com"): "update", record("www.example.com"): "delete"},
    ),
    "wildcard_added": case(call(*NAMES, "*.www.example.com"), BEFORE, OTHER_CERTIFICATE | SAME_RECORDS),
    "key_changed": case(call(*NAMES, more='key_algorithm = "EC_secp384r1"'), BEFORE, OTHER_CERTIFICATE | SAME_RECORDS),
    # Only the record moves: the certificate, and whatever uses it, stays as it is.
    "subdomain_delegated": case(
        call(*NAMES, zones='"example.com" = "Z1", "www.example.com" = "Z2"'),
        BEFORE,
        {record("www.example.com"): "replace", WAIT: "replace"},
    ),
    "timeout_changed": case(call(*NAMES, more='issuance_timeout = "1h"'), BEFORE),
}
