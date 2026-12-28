<div align="center">
  <img src="docs/imgs/logo-tfbox.png" width="200" alt="tfbox logo">
</div>

# tfbox

Terraform modules for AWS, secure by default and versioned one by one. Every version goes through a real apply on AWS before it is released, except those of `acm-certificate`: AWS only issues a certificate for a registered domain, and the tests have none.

## Modules

| Module | What it creates |
| --- | --- |
| [`acm-certificate`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95acm%E2%80%92certificate) | Public ACM certificate, already issued when its ARN comes out, with the Route 53 records that prove its domains |
| [`api-gateway`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95api%E2%80%92gateway) | HTTP API of API Gateway with routes to Lambda functions, private services, public URLs and AWS actions, with a request limit, access logs and, optionally, authorizers, CORS and a custom domain |
| [`api-gateway-rest`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95api%E2%80%92gateway%E2%80%92rest) | REST API of API Gateway, called like `api-gateway`, from routes or from an OpenAPI contract, with a request limit, access and execution logs and, optionally, authorizers, a key and a quota for each client, a cache, request validation, a WAF web ACL, a private network and a custom domain |
| [`cloudfront-distribution`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95cloudfront%E2%80%92distribution) | CloudFront distribution that serves private S3 buckets, internal load balancers and HTTPS servers from one HTTPS address, with access logs and, optionally, clean URLs, redirects, custom domains, error pages and a WAF web ACL |
| [`dynamodb-table`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95dynamodb%E2%80%92table) | DynamoDB table protected against deletion and with continuous backup and, optionally, global indexes, a stream, TTL, a consumption limit, a KMS key, an access policy and the diagnosis of its throttling |
| [`ecs-cluster`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95ecs%E2%80%92cluster) | ECS cluster, with its capacity providers and default capacity provider strategy |
| [`ecs-service`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95ecs%E2%80%92service) | ECS service on Fargate from an image or from the directory of the code, with its log group and, optionally, a security group, autoscaling and traffic from a load balancer |
| [`iam-role`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95iam%E2%80%92role) | IAM role, with its policies written as template files |
| [`lambda-function`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95lambda%E2%80%92function) | Lambda function from a directory of code or from a zip that is ready, with its log group and, optionally, a schedule and access to a VPC |
| [`lambda-layer`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95lambda%E2%80%92layer) | Lambda layer from a list of Python requirements |
| [`load-balancer`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95load%E2%80%92balancer) | Application or Network Load Balancer for several services to share, with HTTPS, the redirect from HTTP and, optionally, a security group, logs, fixed addresses and a WAF web ACL |
| [`rds-aurora`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95rds%E2%80%92aurora) | Private and encrypted Aurora database, PostgreSQL or MySQL, that scales by itself, with a generated password and the connection strings of each application, to write and to read, in Secrets Manager and, optionally, more instances, a pause when nobody uses it, SQL over HTTPS, a restore, a clone and the migration of an `rds-instance` |
| [`rds-instance`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95rds%E2%80%92instance) | Private and encrypted RDS database of any engine but Aurora, with a generated password and the connection strings of each application in Secrets Manager and, optionally, read replicas, a second zone, a restore from a backup and a copy of the backups in another region |
| [`route53-zone`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95route53%E2%80%92zone) | Public Route 53 zone of a domain or of a subdomain, with its records and, optionally, the log of its DNS queries |
| [`s3-bucket`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95s3%E2%80%92bucket) | Private S3 bucket that keeps deleted objects for 35 days, with lifecycle rules, policies of several owners and, optionally, a KMS key, logs of AWS services, CORS, notifications, an object lock and replication |
| [`secretsmanager-secret`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95secretsmanager%E2%80%92secret) | Secret of an application in Secrets Manager, with keys that the module draws, that somebody writes outside or that the caller hands over, none of them in the state, ready for `ecs-service` and, optionally, with a KMS key, an access policy, a rotation function and, for keys written outside only, replicas in other regions |
| [`sns-topic`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95sns%E2%80%92topic) | SNS topic, standard or FIFO, with its subscriptions |
| [`sqs-queue`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95sqs%E2%80%92queue) | SQS queue, standard or FIFO, with an optional dead-letter queue |
| [`vpc`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95vpc) | VPC with public, private and isolated subnets in each Availability Zone, free access to S3 and DynamoDB and, optionally, NAT gateways, endpoints of other services, with the DNS name of each one, and a flow log |
| [`waf-web-acl`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95waf%E2%80%92web%E2%80%92acl) | AWS WAF web ACL that blocks common attacks, addresses of bad reputation and floods from one address, for CloudFront, a load balancer or a REST API, with exceptions by path, rules of your own, a rehearsal mode and masked logs |

Each link goes to the page of the module on the Wiki, with its design decisions, inputs, outputs and changelog.

## Usage

```hcl
module "orders_queue" {
  source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/sqs-queue/v1.0.0"

  name = "orders"
}
```

The `ref` is the tag of the version, always in the format `aws/<module>/vX.Y.Z`. It holds only that module, so the `source` takes no subdirectory (`//modules/aws/sqs-queue`). The published versions are in the [releases](https://github.com/ThiagoPanini/tfbox/releases).

The modules require Terraform 1.15 or later. The minimum version of the AWS provider, always 6 or later, is on the page of each module.
