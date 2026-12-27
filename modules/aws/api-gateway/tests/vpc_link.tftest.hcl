mock_provider "aws" {}

override_resource {
  target          = aws_apigatewayv2_vpc_link.this
  override_during = plan
  values          = { id = "vl1234" }
}

override_resource {
  target          = aws_security_group.vpc_link
  override_during = plan
  values          = { id = "sg-0link" }
}

variables {
  name     = "shop"
  vpc_link = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-a", "subnet-b"] }
  integrations = {
    orders = {
      load_balancer = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2" }
    }
  }
  routes = {
    "ANY /orders/{proxy+}" = { integration = "orders", authorization = "iam" }
  }
}

run "creates_a_link_to_the_private_network" {
  command = plan

  assert {
    condition = (
      aws_apigatewayv2_vpc_link.this[0].name == "shop" &&
      toset(aws_apigatewayv2_vpc_link.this[0].subnet_ids) == toset(["subnet-a", "subnet-b"]) &&
      toset(aws_apigatewayv2_vpc_link.this[0].security_group_ids) == toset(["sg-0link"])
    )
    error_message = "The link must be in the subnets of vpc_link, with its own security group."
  }

  assert {
    condition = (
      aws_security_group.vpc_link[0].name == "shop-vpc-link" &&
      aws_security_group.vpc_link[0].vpc_id == "vpc-0123456789abcdef0"
    )
    error_message = "The group of the link must be in its VPC, with a name that starts with the one of the API."
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.load_balancer) == 0 && length(aws_vpc_security_group_egress_rule.vpc_link) == 0
    error_message = "Without the security group of a load balancer, the module writes no rule."
  }
}

run "reaches_a_load_balancer_through_the_link" {
  command = plan

  assert {
    condition = (
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].integration_type == "HTTP_PROXY" &&
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].integration_method == "ANY" &&
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].integration_uri == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
    )
    error_message = "The integration must forward the request to the listener, with its method."
  }

  assert {
    condition = (
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].connection_type == "VPC_LINK" &&
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].connection_id == "vl1234" &&
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].payload_format_version == "1.0"
    )
    error_message = "A load balancer must be reached through the VPC link, in the one format of an HTTP destination."
  }

  assert {
    condition = (
      length(aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].tls_config) == 0 &&
      length(aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].request_parameters) == 0
    )
    error_message = "Without server_name, the link must speak HTTP and change no header."
  }
}

run "checks_the_name_on_the_certificate_and_sends_it_as_the_host" {
  command = plan

  variables {
    integrations = {
      orders = {
        load_balancer = {
          listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
          server_name  = "orders.example.com"
        }
        request_parameters = { "overwrite:path" = "$request.path" }
      }
    }
  }

  assert {
    condition     = aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].tls_config[0].server_name_to_verify == "orders.example.com"
    error_message = "With server_name, the link must speak HTTPS and check the name on the certificate."
  }

  assert {
    condition = aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].request_parameters == tomap({
      "overwrite:header.Host" = "orders.example.com"
      "overwrite:path"        = "$request.path"
    })
    error_message = "The load balancer must receive server_name as the host, along with the other changes to the request."
  }
}

run "refuses_a_host_header_written_twice" {
  command = plan

  variables {
    integrations = {
      orders = {
        load_balancer = {
          listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
          server_name  = "orders.example.com"
        }
        request_parameters = { "overwrite:header.host" = "shop.example.com" }
      }
    }
  }

  expect_failures = [var.integrations]
}

run "leaves_the_host_header_to_you_without_a_server_name" {
  command = plan

  variables {
    integrations = {
      orders = {
        load_balancer      = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2" }
        request_parameters = { "overwrite:header.Host" = "shop.example.com" }
      }
    }
  }

  assert {
    condition     = aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].request_parameters == tomap({ "overwrite:header.Host" = "shop.example.com" })
    error_message = "Without server_name, the host that you write must reach the load balancer."
  }
}

run "reaches_a_service_of_cloud_map_through_the_link" {
  command = plan

  variables {
    integrations = {
      orders = {
        service_discovery = { arn = "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-utcrh6wavdkggqtk" }
      }
    }
  }

  assert {
    condition = (
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].integration_type == "HTTP_PROXY" &&
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].integration_method == "ANY" &&
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].integration_uri == "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-utcrh6wavdkggqtk" &&
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].connection_type == "VPC_LINK" &&
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].connection_id == "vl1234"
    )
    error_message = "The integration must forward the request to the service of Cloud Map, through the VPC link."
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.load_balancer) == 0 && length(aws_vpc_security_group_egress_rule.vpc_link) == 0
    error_message = "The rules of a service of Cloud Map are of whoever creates it."
  }
}

run "uses_a_link_that_exists" {
  command = plan

  variables {
    vpc_link    = null
    vpc_link_id = "vl9999"
    integrations = {
      orders = {
        load_balancer = {
          listener_arn   = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
          security_group = { id = "sg-0alb" }
        }
      }
    }
  }

  assert {
    condition     = aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].connection_id == "vl9999"
    error_message = "The integration must go through the link of vpc_link_id."
  }

  assert {
    condition     = length(aws_apigatewayv2_vpc_link.this) == 0 && length(aws_security_group.vpc_link) == 0
    error_message = "With a link that exists, the module creates none."
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.load_balancer) == 0 && length(aws_vpc_security_group_egress_rule.vpc_link) == 0
    error_message = "With a link that exists, the module writes no rule: whoever owns it does."
  }

  assert {
    condition     = output.vpc_link_id == "vl9999" && output.vpc_link_security_group_id == null
    error_message = "The module must give the ID of the link it uses, and no group of its own."
  }
}

run "gives_the_link_and_its_group" {
  command = plan

  assert {
    condition     = output.vpc_link_id == "vl1234" && output.vpc_link_security_group_id == "sg-0link"
    error_message = "The module must give the link that it creates, and its group, which what is behind lets in."
  }
}

run "lets_the_link_out_to_the_load_balancer_and_in" {
  command = plan

  variables {
    integrations = {
      orders = {
        load_balancer = {
          listener_arn   = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
          security_group = { id = "sg-0alb" }
        }
      }
      admin = {
        load_balancer = {
          listener_arn   = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/2222222222222222"
          port           = 8443
          security_group = { id = "sg-0alb" }
        }
      }
    }
  }

  assert {
    condition = (
      aws_vpc_security_group_egress_rule.vpc_link["orders"].security_group_id == "sg-0link" &&
      aws_vpc_security_group_egress_rule.vpc_link["orders"].referenced_security_group_id == "sg-0alb" &&
      aws_vpc_security_group_egress_rule.vpc_link["orders"].ip_protocol == "tcp" &&
      aws_vpc_security_group_egress_rule.vpc_link["orders"].from_port == 443 &&
      aws_vpc_security_group_egress_rule.vpc_link["orders"].to_port == 443
    )
    error_message = "The link must be let out to the load balancer, on port 443 by default."
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.load_balancer["orders"].security_group_id == "sg-0alb" &&
      aws_vpc_security_group_ingress_rule.load_balancer["orders"].referenced_security_group_id == "sg-0link" &&
      aws_vpc_security_group_ingress_rule.load_balancer["orders"].from_port == 443 &&
      aws_vpc_security_group_ingress_rule.load_balancer["orders"].to_port == 443
    )
    error_message = "The load balancer must let the link in, on the same port."
  }

  assert {
    condition = (
      aws_vpc_security_group_egress_rule.vpc_link["admin"].from_port == 8443 &&
      aws_vpc_security_group_ingress_rule.load_balancer["admin"].to_port == 8443
    )
    error_message = "The rules must be for the port of each listener."
  }

  assert {
    condition = (
      startswith(aws_vpc_security_group_egress_rule.vpc_link["orders"].description, "To the load balancer of ") &&
      aws_vpc_security_group_ingress_rule.load_balancer["orders"].description == "From the VPC link of shop"
    )
    error_message = "Each rule must say what it is for."
  }
}

run "refuses_a_link_to_create_along_with_one_that_exists" {
  command = plan

  variables {
    vpc_link_id = "vl9999"
  }

  expect_failures = [var.vpc_link_id]
}

run "refuses_a_link_without_subnets" {
  command = plan

  variables {
    vpc_link = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = [] }
  }

  expect_failures = [var.vpc_link]
}

# Without a VPC, AWS would create the group in the default one.
run "refuses_a_link_without_a_vpc" {
  command = plan

  variables {
    vpc_link = { vpc_id = null, subnet_ids = ["subnet-a"] }
  }

  expect_failures = [var.vpc_link]
}

run "refuses_a_listener_that_is_not_the_arn_of_one" {
  command = plan

  variables {
    integrations = {
      orders = { load_balancer = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/main/50dc6c495c0c9188" } }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_service_of_cloud_map_that_is_not_the_arn_of_one" {
  command = plan

  variables {
    integrations = {
      orders = { service_discovery = { arn = "arn:aws:servicediscovery:ca-central-1:123456789012:namespace/ns-utcrh6wavdkggqtk" } }
    }
  }

  expect_failures = [var.integrations]
}

# Not in the real apply, as a cost: a Network Load Balancer would be a second fixed charge, next to the
# one of the Application Load Balancer.
run "reaches_the_listener_of_a_network_load_balancer" {
  command = plan

  variables {
    integrations = {
      orders = {
        load_balancer = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/net/main/50dc6c495c0c9188/f2f7dc8efc522ab2" }
      }
    }
  }

  assert {
    condition = (
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].integration_uri == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/net/main/50dc6c495c0c9188/f2f7dc8efc522ab2" &&
      aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].connection_type == "VPC_LINK" &&
      length(aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].tls_config) == 0
    )
    error_message = "A listener of a Network Load Balancer must be reached through the link, in plain HTTP without server_name."
  }
}

run "takes_a_query_that_picks_the_instances" {
  command = plan

  variables {
    integrations = {
      orders = { service_discovery = { arn = "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-utcrh6wavdkggqtk?stage=prod" } }
    }
  }

  assert {
    condition     = endswith(aws_apigatewayv2_integration.this["ANY /orders/{proxy+}"].integration_uri, "?stage=prod")
    error_message = "The query of the service must reach AWS."
  }
}

run "refuses_a_load_balancer_without_a_link" {
  command = plan

  variables {
    vpc_link = null
  }

  expect_failures = [var.integrations]
}

run "refuses_a_service_of_cloud_map_without_a_link" {
  command = plan

  variables {
    vpc_link = null
    integrations = {
      orders = { service_discovery = { arn = "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-utcrh6wavdkggqtk" } }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_two_private_destinations_in_one_integration" {
  command = plan

  variables {
    integrations = {
      orders = {
        load_balancer     = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2" }
        service_discovery = { arn = "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-utcrh6wavdkggqtk" }
      }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_security_group_without_its_id" {
  command = plan

  variables {
    integrations = {
      orders = {
        load_balancer = {
          listener_arn   = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
          security_group = { id = null }
        }
      }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_the_same_rule_twice" {
  command = plan

  variables {
    integrations = {
      orders = {
        load_balancer = {
          listener_arn   = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
          security_group = { id = "sg-0alb" }
        }
      }
      admin = {
        load_balancer = {
          listener_arn   = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/2222222222222222"
          security_group = { id = "sg-0alb" }
        }
      }
    }
  }

  expect_failures = [var.integrations]
}
