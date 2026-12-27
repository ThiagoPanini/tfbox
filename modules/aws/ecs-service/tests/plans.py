"""What the module does to a service that already exists, planned with the real provider by check:plans.

The Cloud Map service has a block that the provider marks as deprecated and that has to stay: without
it, the provider plans to recreate the Cloud Map service on every plan. When a case turns red after a
new version of the provider, see whether the module still needs its way around it.
"""

import json

ACCOUNT = "123456789012"
CLUSTER = f"arn:aws:ecs:ca-central-1:{ACCOUNT}:cluster/main"
ROLE = f"arn:aws:iam::{ACCOUNT}:role/orders-execution"
IMAGE = "public.ecr.aws/docker/library/busybox:1.37"
TASK_DEFINITION = f"arn:aws:ecs:ca-central-1:{ACCOUNT}:task-definition/orders:1"
REGISTRY = f"arn:aws:servicediscovery:ca-central-1:{ACCOUNT}:service/srv-orders"
NAMESPACE = "ns-e4anhexample0004"
PORT = 8080

SERVICE = "aws_ecs_service.this[0]"
CLOUD_MAP = "aws_service_discovery_service.this[0]"
INGRESS = f'aws_vpc_security_group_ingress_rule.service_discovery["{PORT}"]'
EGRESS = f'aws_vpc_security_group_egress_rule.service_discovery["{PORT}"]'


def call(*lines):
    return "\n".join(
        (
            'name               = "orders"',
            f'cluster_arn        = "{CLUSTER}"',
            'subnet_ids         = ["subnet-a", "subnet-b"]',
            f'execution_role_arn = "{ROLE}"',
            f'image              = "{IMAGE}"',
            f"port               = {PORT}",
            'health_check       = { command = ["CMD", "/server", "health"] }',
            'security_group     = { vpc_id = "vpc-main", egress_rules = {} }',
            *lines,
        )
    )


DISCOVERY = f'service_discovery = {{ namespace_id = "{NAMESPACE}", security_group = {{ id = "sg-api" }} }}'


def log_group():
    return {
        "id": "/ecs/orders",
        "name": "/ecs/orders",
        "name_prefix": "",
        "arn": f"arn:aws:logs:ca-central-1:{ACCOUNT}:log-group:/ecs/orders",
        "region": "ca-central-1",
        "retention_in_days": 30,
        "kms_key_id": "",
        "log_group_class": "STANDARD",
        "deletion_protection_enabled": False,
        "skip_destroy": False,
        "tags": {},
        "tags_all": {},
    }


def task_definition():
    container = {
        "name": "orders",
        "image": IMAGE,
        "readonlyRootFilesystem": True,
        "stopTimeout": 30,
        "healthCheck": {"command": ["CMD", "/server", "health"], "interval": 30, "timeout": 5, "retries": 3},
        "linuxParameters": {"tmpfs": [{"containerPath": "/tmp", "size": 64}]},
        "portMappings": [{"name": "main", "containerPort": PORT}],
        "logConfiguration": {
            "logDriver": "awslogs",
            "options": {
                "awslogs-group": "/ecs/orders",
                "awslogs-region": "ca-central-1",
                "awslogs-stream-prefix": "ecs",
                "mode": "non-blocking",
                "max-buffer-size": "10m",
            },
        },
    }
    return {
        "schema_version": 1,
        "id": "orders",
        "family": "orders",
        "arn": TASK_DEFINITION,
        "arn_without_revision": TASK_DEFINITION.rpartition(":")[0],
        "revision": 1,
        "container_definitions": json.dumps([container]),
        "cpu": "256",
        "memory": "512",
        "network_mode": "awsvpc",
        "requires_compatibilities": ["FARGATE"],
        "execution_role_arn": ROLE,
        "task_role_arn": "",
        "runtime_platform": [{"operating_system_family": "LINUX", "cpu_architecture": "X86_64"}],
        "enable_fault_injection": False,
        "ephemeral_storage": [],
        "ipc_mode": "",
        "pid_mode": "",
        "placement_constraints": [],
        "proxy_configuration": [],
        "region": "ca-central-1",
        "skip_destroy": False,
        "tags": {},
        "tags_all": {},
        "track_latest": False,
        "volume": [],
    }


def security_group():
    return {
        "schema_version": 1,
        "id": "sg-service",
        "name": "orders",
        "name_prefix": "",
        "description": "Tasks of the ECS service of the same name",
        "vpc_id": "vpc-main",
        "arn": f"arn:aws:ec2:ca-central-1:{ACCOUNT}:security-group/sg-service",
        "owner_id": ACCOUNT,
        "region": "ca-central-1",
        "revoke_rules_on_delete": False,
        "ingress": [],
        "egress": [],
        "tags": {},
        "tags_all": {},
    }


def rule(identifier, group, referenced, description):
    return {
        "id": identifier,
        "security_group_rule_id": identifier,
        "arn": f"arn:aws:ec2:ca-central-1:{ACCOUNT}:security-group-rule/{identifier}",
        "security_group_id": group,
        "referenced_security_group_id": referenced,
        "description": description,
        "ip_protocol": "tcp",
        "from_port": PORT,
        "to_port": PORT,
        "region": "ca-central-1",
        "tags": None,
        "tags_all": {},
    }


def cloud_map():
    return {
        "id": "srv-orders",
        "name": "orders",
        "arn": REGISTRY,
        "namespace_id": NAMESPACE,
        "type": "DNS_HTTP",
        "description": "",
        "dns_config": [
            {"namespace_id": NAMESPACE, "routing_policy": "MULTIVALUE", "dns_records": [{"type": "SRV", "ttl": 10}]}
        ],
        "health_check_config": [],
        "health_check_custom_config": [{"failure_threshold": 1}],
        "force_destroy": True,
        "region": "ca-central-1",
        "tags": {},
        "tags_all": {},
    }


def service(*registries):
    return {
        "schema_version": 1,
        "id": f"arn:aws:ecs:ca-central-1:{ACCOUNT}:service/main/orders",
        "arn": f"arn:aws:ecs:ca-central-1:{ACCOUNT}:service/main/orders",
        "name": "orders",
        "cluster": CLUSTER,
        "task_definition": TASK_DEFINITION,
        "desired_count": 1,
        "capacity_provider_strategy": [{"capacity_provider": "FARGATE", "base": 0, "weight": 1}],
        "force_new_deployment": True,
        "network_configuration": [
            {"subnets": ["subnet-a", "subnet-b"], "security_groups": ["sg-service"], "assign_public_ip": False}
        ],
        "service_registries": list(registries),
        "enable_execute_command": False,
        "load_balancer": [],
        "health_check_grace_period_seconds": 0,
        "platform_version": "LATEST",
        "availability_zone_rebalancing": "ENABLED",
        "deployment_circuit_breaker": [{"enable": True, "rollback": True}],
        "deployment_configuration": [
            {
                "strategy": "ROLLING",
                "bake_time_in_minutes": "0",
                "canary_configuration": [],
                "lifecycle_hook": [],
                "linear_configuration": [],
            }
        ],
        "deployment_controller": [{"type": "ECS"}],
        "deployment_maximum_percent": 200,
        "deployment_minimum_healthy_percent": 100,
        "enable_ecs_managed_tags": True,
        "propagate_tags": "SERVICE",
        "scheduling_strategy": "REPLICA",
        "wait_for_steady_state": True,
        "iam_role": f"arn:aws:iam::{ACCOUNT}:role/aws-service-role/ecs.amazonaws.com/AWSServiceRoleForECS",
        "launch_type": "",
        "region": "ca-central-1",
        "tags": {},
        "tags_all": {},
        "triggers": {},
    }


REGISTRATION = {"registry_arn": REGISTRY, "container_name": "orders", "container_port": PORT, "port": 0}

WITHOUT = {
    "aws_cloudwatch_log_group.this": log_group(),
    "aws_ecs_task_definition.this": task_definition(),
    "aws_security_group.this[0]": security_group(),
    SERVICE: service(),
}

CASES = {
    # The Cloud Map service, the rules and the registration stay as they are on the second plan.
    "unchanged": case(
        call(DISCOVERY),
        {
            **WITHOUT,
            SERVICE: service(REGISTRATION),
            CLOUD_MAP: cloud_map(),
            INGRESS: rule("sgr-in", "sg-service", "sg-api", "From the callers of the service"),
            EGRESS: rule("sgr-out", "sg-api", "sg-service", "To the ECS service orders"),
        },
    ),
    # Turning it on in a service that exists updates the service, and recreates nothing.
    "turned_on": case(
        call(DISCOVERY),
        WITHOUT,
        {CLOUD_MAP: "create", INGRESS: "create", EGRESS: "create", SERVICE: "update"},
    ),
}
