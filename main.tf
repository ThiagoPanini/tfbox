/**
 * Creates the secret of an application in Secrets Manager, as a list of named keys. Each key says
 * where its value comes from: the module draws it, somebody writes it outside of Terraform, or the
 * caller hands it over. The module keeps no value in the state and shows none in a plan.
 *
 * ```hcl
 * module "secrets" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/secretsmanager-secret/vX.Y.Z"
 *
 *   name = "orders"
 *
 *   keys = {
 *     SESSION_SECRET = { generated = {} } # drawn by the module
 *     EMAIL_API_KEY  = {}                 # written outside
 *   }
 * }
 * ```
 *
 * `ecs_secrets` has a reference to each key, for the `secrets` of the `ecs-service` module. The role
 * that reads them needs `secretsmanager:GetSecretValue` on `arn`, and `kms:Decrypt` too if the
 * encryption key is yours. Whoever reads one key can read all of them, so what has to be apart goes in
 * another call of the module. AWS charges US$ 0.40 a month for the secret, no matter how many keys it
 * has, as much for each replica, and US$ 0.05 for each 10,000 reads. Only a secret whose keys are all
 * written outside takes replicas: see `replicas`.
 *
 * The keys written outside are together in the current version of the secret, which the module never
 * writes: nothing done there is undone. Each key that Terraform writes is in another version, of its
 * own, so writing one does not touch the others. The former value of a key stays in a version without
 * a label, until the secret has more than 100 of them: whoever reads the secret can still read it there.
 *
 * To write the ones from outside on the console, open the secret, choose "Retrieve secret value" and
 * then "Edit", and add a row for each key. A command replaces all of them at once, so its JSON has every
 * key written outside. This one reads it from the terminal, and leaves it out of the shell history:
 *
 * ```sh
 * aws secretsmanager put-secret-value --secret-id orders --secret-string file:///dev/stdin
 * ```
 *
 * The console only shows the current version. To see a key that Terraform wrote, take its version from
 * `version_ids`:
 *
 * ```sh
 * aws secretsmanager get-secret-value --secret-id orders --version-id <version>
 * ```
 *
 * A task of ECS does not start while one of its keys has no value, and the error has the name of the
 * key. So create the secret first, write what comes from outside, and only then create the service. ECS
 * reads the secret when a task starts: after a change made outside, start a new deployment. When it is
 * Terraform that writes the key, the reference changes, and the same apply replaces the tasks.
 *
 * A new value is in place before the old one goes, and Terraform passes that order on to whatever feeds
 * `name`, `keys`, `values`, `tags` or another argument of the secret: when a resource of yours there is
 * replaced, the new one is created before the old one is destroyed, even with
 * `create_before_destroy = false`. Give it a `name_prefix`, not a fixed name, which the new one cannot
 * take while the old one has it.
 *
 * Deleting the secret keeps its name taken for the days of `recovery_window_in_days`, 30 by default, in
 * which it can be restored. Changing the name creates another secret, with other drawn values and without
 * the ones written outside. To bring in a secret that already exists, import the secret, and never a
 * version, whose value would go to the state. Its current value stays as it is.
 */

resource "aws_secretsmanager_secret" "this" {
  name                    = var.name
  description             = var.description
  kms_key_id              = var.encryption.kms_key_arn
  recovery_window_in_days = var.recovery_window_in_days

  dynamic "replica" {
    for_each = var.replicas

    content {
      region     = replica.key
      kms_key_id = replica.value.kms_key_arn
    }
  }

  tags = var.tags
}

# Not the policy argument of the secret, which would turn a policy that names the secret into a cycle,
# and cannot refuse public access.
resource "aws_secretsmanager_secret_policy" "this" {
  count = var.access_policy == null ? 0 : 1

  secret_arn          = aws_secretsmanager_secret.this.arn
  policy              = var.access_policy.file == null ? var.access_policy.json : file(var.access_policy.file)
  block_public_policy = true
}
