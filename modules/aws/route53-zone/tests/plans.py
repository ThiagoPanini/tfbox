"""What a change does to a zone and to records that exist, planned with the real provider by check:plans.

The simulated provider of the unit tests plans everything as new, and neither normalizes a name nor
knows what a change recreates. When one of these cases turns red after a new version of the provider,
see whether the module still needs what it guards. The last cases are about values that are only known
at the apply, which a unit test cannot pass to the module.
"""

ZONE_ID = "Z0000000000000EXAMPLE"
NAME_SERVERS = ["ns-1.awsdns-01.com", "ns-2.awsdns-02.net", "ns-3.awsdns-03.org", "ns-4.awsdns-04.co.uk"]

ZONE = "aws_route53_zone.this"
WWW = 'aws_route53_record.this["www"]'
# The resources of query_log.
QUERY_LOG = [
    "aws_cloudwatch_log_group.queries[0]",
    "aws_cloudwatch_log_resource_policy.queries[0]",
    "aws_route53_query_log.this[0]",
]


def zone(**changed):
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
        **changed,
    }


def www_state():
    """The state of the record that www() declares, as the provider reads it, with the module's TTL."""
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


def call(*records, name="example.test", **arguments):
    """A call of the module whose records, in HCL, are given by their keys and bodies.

    The other arguments are given in HCL too.
    """
    body = "\n".join(f"{key} = {{ {fields} }}" for key, fields in records)
    others = "".join(f"\n{argument} = {value}" for argument, value in arguments.items())
    return f'name = "{name}"\nrecords = {{\n{body}\n}}{others}'


def www(name="www.example.test", kind="A", values='["192.0.2.10"]'):
    return "www", f'name = "{name}", type = "{kind}", values = {values}'


# Records with what only the apply tells, one for each thing that the checks of records look at.
# The values come from the zone of the same case.
UNKNOWN = (
    ("address", 'name = "a.example.test", type = "A", values = [module.CASE.zone_id]'),
    ("address_ipv6", 'name = "a.example.test", type = "AAAA", values = [module.CASE.zone_id]'),
    ("text", 'name = "a.example.test", type = "TXT", values = [module.CASE.zone_id]'),
    ("alias", 'name = "b.example.test", type = "A", alias = { dns_name = module.CASE.arn, '
        "zone_id = module.CASE.zone_id, evaluate_target_health = true }"),
    ("canonical", 'name = "c.example.test", type = "CNAME", values = [module.CASE.zone_id]'),
    ("delegation", 'name = "child.example.test", type = "NS", values = module.CASE.name_servers'),
    ("named", 'name = "${module.CASE.zone_id}.example.test", type = "A", values = ["192.0.2.10"]'),
    ("typed", 'name = "d.example.test", type = module.CASE.zone_id == "" ? "AAAA" : "A", values = ["192.0.2.10"]'),
)


CASES = {
    "unchanged": case(call(www()), {ZONE: zone(), WWW: www_state()}),
    # The provider ignores the case and the trailing dot, which ACM writes.
    "name_with_capitals_and_a_trailing_dot": case(
        call(www(name="WWW.example.test.")), {ZONE: zone(), WWW: www_state()}
    ),
    # prevent_destroy: another name is another zone.
    "zone_renamed": case(
        call(name="example-two.test"), {ZONE: zone()}, refused="has lifecycle.prevent_destroy set"
    ),
    # In place from the provider 6.53.0, so that the name does not leave the zone for a moment.
    "type_of_a_record_changed": case(
        call(www(kind="CNAME", values='["example.test"]')),
        {ZONE: zone(), WWW: www_state()},
        {WWW: "update"},
    ),
    # The provider keeps it on when the argument is left out, so the module always sends it.
    "accelerated_recovery_removed": case(call(), {ZONE: zone(enable_accelerated_recovery=True)}, {ZONE: "update"}),
    # A delegation set is only chosen when a zone is created: to add one is to create another zone.
    "delegation_set_added": case(
        call(delegation_set_id='"N1PA6795SAM86S"'), {ZONE: zone()}, refused="has lifecycle.prevent_destroy set"
    ),
    # No check refuses what it cannot see yet.
    "values_known_only_at_the_apply": case(
        call(*UNKNOWN),
        changes={ZONE: "create"} | {f'aws_route53_record.this["{key}"]': "create" for key, _ in UNKNOWN},
    ),
    # A key made in the same apply, whose ARN no check can see yet.
    "key_known_only_at_the_apply": case(
        call(query_log="{ kms_key_arn = module.CASE.arn }"), changes={ZONE: "create"} | dict.fromkeys(QUERY_LOG, "create")
    ),
    # And what it cannot see does not hide the mistake of another item, here the @ of the last one.
    "mistake_beside_values_known_only_at_the_apply": case(
        call(*UNKNOWN, ("zz_root", 'name = "@", type = "A", values = ["192.0.2.10"]')),
        refused="must be the full name of a record of the zone",
    ),
    # A single name that is only known at the apply must not hide that two other items are one record,
    # www.example.test and WWW.example.test. here. Their names come from the zone, which validate does
    # not know: a mistake that it already sees stops it before the plan of the other refused cases.
    "repeated_record_beside_a_name_known_only_at_the_apply": case(
        call(
            ("named", 'name = "${module.CASE.zone_id}.example.test", type = "A", values = ["192.0.2.10"]'),
            ("www", 'name = "www.${module.CASE.name}", type = "A", values = ["192.0.2.10"]'),
            ("zz_www", 'name = "WWW.${module.CASE.name}.", type = "A", values = ["192.0.2.11"]'),
        ),
        refused="must not be the same in two items",
    ),
}
