"""What a change does to a zone and to records that exist, planned with the real provider by check:plans.

The simulated provider of the unit tests plans everything as new, and neither normalizes a name nor
knows what a change recreates. When one of these cases turns red after a new version of the provider,
see whether the module still needs what it guards.
"""

ZONE_ID = "Z0000000000000EXAMPLE"
NAME_SERVERS = ["ns-1.awsdns-01.com", "ns-2.awsdns-02.net", "ns-3.awsdns-03.org", "ns-4.awsdns-04.co.uk"]

ZONE = "aws_route53_zone.this"
WWW = 'aws_route53_record.this["www"]'


def zone():
    """A zone with the defaults of the module."""
    return {
        "id": ZONE_ID,
        "zone_id": ZONE_ID,
        "name": "example.test",
        "arn": f"arn:aws:route53:::hostedzone/{ZONE_ID}",
        "comment": "Managed by Terraform",
        "delegation_set_id": "",
        "enable_accelerated_recovery": False,
        "force_destroy": False,
        "name_servers": NAME_SERVERS,
        "primary_name_server": NAME_SERVERS[0],
        "tags": {},
        "tags_all": {},
        "vpc": [],
    }


def record():
    """The record of www(), as the provider reads it, with the TTL that the module gives it."""
    return {
        "schema_version": 2,
        "id": f"{ZONE_ID}_www.example.test_A",
        "zone_id": ZONE_ID,
        "name": "www.example.test",
        "fqdn": "www.example.test",
        "type": "A",
        "ttl": 300,
        "records": ["192.0.2.10"],
        "alias": [],
        "multivalue_answer_routing_policy": False,
        "health_check_id": "",
        "set_identifier": "",
    }


def call(*records, name="example.test"):
    """A call of the module whose records, in HCL, are given by their keys and bodies."""
    body = "\n".join(f"{key} = {{ {fields} }}" for key, fields in records)
    return f'name = "{name}"\nrecords = {{\n{body}\n}}'


def www(name="www.example.test", kind="A", values='["192.0.2.10"]'):
    return "www", f'name = "{name}", type = "{kind}", values = {values}'


CASES = {
    "unchanged": case(call(www()), {ZONE: zone(), WWW: record()}),
    # The provider ignores the case and the trailing dot, which ACM writes.
    "name_with_capitals_and_a_trailing_dot": case(
        call(www(name="WWW.example.test.")), {ZONE: zone(), WWW: record()}
    ),
    # prevent_destroy: another name is another zone.
    "zone_renamed": case(
        call(name="example-two.test"), {ZONE: zone()}, refused="has lifecycle.prevent_destroy set"
    ),
    # In place from the provider 6.53.0, so that the name does not leave the zone for a moment.
    "type_of_a_record_changed": case(
        call(www(kind="CNAME", values='["example.test"]')),
        {ZONE: zone(), WWW: record()},
        {WWW: "update"},
    ),
}
