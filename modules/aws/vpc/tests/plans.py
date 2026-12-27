"""What the module does to a network that already exists, planned with the real provider by check:plans."""

import json

A, B, D = "ca-central-1a", "ca-central-1b", "ca-central-1d"
IDS = {A: "cac1-az1", B: "cac1-az2", D: "cac1-az4"}
LAYERS = {"public": 0, "private": 1, "isolated": 2}
ARN = "arn:aws:ec2:ca-central-1:123456789012"
TAGS = {"tags": None, "region": "ca-central-1"}


def answer(operation, request, resources):
    """The module reads the zones to warn about the ones that private integrations refuse."""
    if operation != "DescribeAvailabilityZones":
        return None
    zones = "".join(
        f"<item><zoneName>{name}</zoneName><zoneId>{zone_id}</zoneId><zoneState>available</zoneState>"
        f"<regionName>ca-central-1</regionName><zoneType>availability-zone</zoneType></item>"
        for name, zone_id in IDS.items()
    )
    return f'<R xmlns="http://ec2.amazonaws.com/doc/2016-11-15/"><availabilityZoneInfo>{zones}</availabilityZoneInfo></R>'


def named(name):
    return {"tags": {"Name": name}, "tags_all": {"Name": name}, "region": "ca-central-1"}


def network(zones, nat_zones=(), hand_rule=False):
    """The state of a network of the module, with both gateway endpoints."""
    rule = {
        "cidr_blocks": ["0.0.0.0/0"], "description": "by hand", "from_port": 22, "to_port": 22, "protocol": "tcp",
        "ipv6_cidr_blocks": [], "prefix_list_ids": [], "security_groups": [], "self": False,
    }  # fmt: skip
    state = {
        "aws_vpc.this": named("CASE") | {
            "schema_version": 1, "id": "vpc-1", "arn": f"{ARN}:vpc/vpc-1", "owner_id": "123456789012",
            "cidr_block": "10.0.0.0/16", "instance_tenancy": "default", "enable_dns_support": True,
            "enable_dns_hostnames": True, "enable_network_address_usage_metrics": False,
            "assign_generated_ipv6_cidr_block": False, "network_firewall_association": [],
        },
        "aws_default_security_group.this": named("CASE-default") | {
            "schema_version": 1, "id": "sg-0", "vpc_id": "vpc-1", "ingress": [rule] if hand_rule else [], "egress": [],
            "name": "default", "description": "default VPC security group", "revoke_rules_on_delete": False,
        },
        "aws_internet_gateway.this": named("CASE") | {"id": "igw-1", "vpc_id": "vpc-1"},
        "aws_route_table.public": named("CASE-public") | {"id": "rtb-public", "vpc_id": "vpc-1", "route": [], "propagating_vgws": []},
        "aws_route_table.isolated": named("CASE-isolated") | {"id": "rtb-isolated", "vpc_id": "vpc-1", "route": [], "propagating_vgws": []},
        "aws_route.public_internet": {
            "region": "ca-central-1", "id": "r-public", "route_table_id": "rtb-public", "destination_cidr_block": "0.0.0.0/0",
            "gateway_id": "igw-1", "origin": "CreateRoute", "state": "active", "igw_firewall": [],
        },
    }  # fmt: skip
    for service in ("s3", "dynamodb"):
        state[f'aws_vpc_endpoint.gateway["{service}"]'] = named(f"CASE-{service}") | {
            "id": f"vpce-{service}", "vpc_id": "vpc-1", "vpc_endpoint_type": "Gateway", "private_dns_enabled": False,
            "service_name": f"com.amazonaws.ca-central-1.{service}", "prefix_list_id": f"pl-{service}",
            "cidr_blocks": [], "dns_entry": [], "dns_options": [], "network_interface_ids": [], "subnet_configuration": [],
            "subnet_ids": [], "security_group_ids": [], "ip_address_type": "ipv4", "state": "available", "route_table_ids": ["rtb-public"],
        }  # fmt: skip
        for key, table in [("public", "rtb-public")] + [(f"private-{zone}", f"rtb-{zone}") for zone in zones]:
            state[f'aws_vpc_endpoint_route_table_association.gateway["{service}/{key}"]'] = {
                "region": "ca-central-1", "id": f"a-{service}-{key}", "vpc_endpoint_id": f"vpce-{service}", "route_table_id": table,
            }  # fmt: skip
    for zone in zones:
        for layer, slot in LAYERS.items():
            state[f'aws_subnet.{layer}["{zone}"]'] = named(f"CASE-{layer}-{zone}") | {
                "schema_version": 1, "id": f"subnet-{layer}-{zone}", "vpc_id": "vpc-1", "availability_zone": zone,
                "cidr_block": f"10.0.{(slot * 8 + 'abcdefgh'.index(zone[-1])) * 8}.0/21", "map_public_ip_on_launch": False,
                "assign_ipv6_address_on_creation": False, "enable_dns64": False, "ipv6_native": False,
                "enable_resource_name_dns_a_record_on_launch": False, "enable_resource_name_dns_aaaa_record_on_launch": False,
                "private_dns_hostname_type_on_launch": "ip-name",
            }  # fmt: skip
            state[f'aws_route_table_association.{layer}["{zone}"]'] = {
                "region": "ca-central-1", "id": f"rtbassoc-{layer}-{zone}", "subnet_id": f"subnet-{layer}-{zone}",
                "route_table_id": f"rtb-{zone}" if layer == "private" else f"rtb-{layer}",
            }  # fmt: skip
        state[f'aws_route_table.private["{zone}"]'] = named(f"CASE-private-{zone}") | {
            "id": f"rtb-{zone}", "vpc_id": "vpc-1", "route": [], "propagating_vgws": [],
        }  # fmt: skip
        if nat_zones:
            state[f'aws_route.private_nat["{zone}"]'] = {
                "region": "ca-central-1", "id": f"r-{zone}", "route_table_id": f"rtb-{zone}", "destination_cidr_block": "0.0.0.0/0",
                "nat_gateway_id": f"nat-{zone if zone in nat_zones else sorted(nat_zones)[0]}", "origin": "CreateRoute", "state": "active",
                "igw_firewall": [],
            }  # fmt: skip
    for zone in nat_zones:
        state[f'aws_eip.nat["{zone}"]'] = named(f"CASE-nat-{zone}") | {
            "id": f"eipalloc-{zone}", "allocation_id": f"eipalloc-{zone}", "domain": "vpc", "public_ip": "192.0.2.1",
        }  # fmt: skip
        state[f'aws_nat_gateway.this["{zone}"]'] = named(f"CASE-nat-{zone}") | {
            "id": f"nat-{zone}", "allocation_id": f"eipalloc-{zone}", "subnet_id": f"subnet-public-{zone}", "public_ip": "192.0.2.1",
            "connectivity_type": "public", "availability_mode": "zonal", "secondary_allocation_ids": [],
            "secondary_private_ip_addresses": [], "secondary_private_ip_address_count": 0, "regional_nat_gateway_address": [],
        }  # fmt: skip
    return state


def call(zones, nat_zones=()):
    nats = ", ".join(f"{json.dumps(zone)} = {{}}" for zone in nat_zones)
    return f'name = "CASE"\ncidr_block = "10.0.0.0/16"\navailability_zones = {json.dumps(zones)}\nnat_gateways = {{ {nats} }}'


def of_zone(zone, action, nat=False):
    """What exists once for each zone."""
    found = {f'aws_subnet.{layer}["{zone}"]': action for layer in LAYERS}
    found |= {f'aws_route_table_association.{layer}["{zone}"]': action for layer in LAYERS}
    found |= {f'aws_vpc_endpoint_route_table_association.gateway["{service}/private-{zone}"]': action for service in ("s3", "dynamodb")}
    found[f'aws_route_table.private["{zone}"]'] = action
    if nat:
        found[f'aws_route.private_nat["{zone}"]'] = action
    return found


def nat_of(zone, action):
    return {f'aws_eip.nat["{zone}"]': action, f'aws_nat_gateway.this["{zone}"]': action}


CASES = {
    "unchanged": case(call([A, B], [A]), network([A, B], [A])),
    "zone_added": case(call([A, B, D], [A]), network([A, B], [A]), of_zone(D, "create", nat=True)),
    "zones_reordered": case(call([B, A], [A]), network([A, B], [A])),
    "first_zone_removed": case(call([B, D], [B]), network([A, B, D], [B]), of_zone(A, "delete", nat=True)),
    "nat_turned_on": case(
        call([A, B], [A]), network([A, B]),
        nat_of(A, "create") | {f'aws_route.private_nat["{zone}"]': "create" for zone in (A, B)},
    ),
    "nat_for_each_zone": case(
        call([A, B], [A, B]), network([A, B], [A]), nat_of(B, "create") | {f'aws_route.private_nat["{B}"]': "update"},
    ),
    "rule_added_by_hand": case(
        call([A, B]), network([A, B], hand_rule=True), {"aws_default_security_group.this": "update"},
    ),
}
