# AWS protects the cluster and not its instances. This empty log group costs nothing, and AWS refuses to delete
# it while the protection is on. Terraform deletes in the reverse order of the dependencies, so it is the first
# to go, and everything that waits for it stays: the database keeps running. It depends on every resource that
# nothing else of the module depends on, and the others come along with those. It has no count, which would
# try to delete it, still protected, when the protection is turned off.
resource "aws_cloudwatch_log_group" "deletion_protection" {
  name                        = "/aws/rds/cluster/${var.name}/deletion-protection"
  deletion_protection_enabled = var.deletion_protection
  tags                        = var.tags

  depends_on = [
    aws_rds_cluster_instance.this,
    aws_vpc_security_group_ingress_rule.client_group,
    aws_vpc_security_group_egress_rule.client_group,
    aws_vpc_security_group_ingress_rule.client_range,
    aws_secretsmanager_secret_version.connection,
    aws_db_event_subscription.cluster,
    aws_db_event_subscription.instances,
    aws_rds_cluster_role_association.this,
  ]
}
