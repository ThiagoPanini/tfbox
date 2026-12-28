# A list of addresses that already exists, which a condition reads by its ARN.
resource "aws_wafv2_ip_set" "partners" {
  name               = "${var.name_prefix}partners"
  scope              = "REGIONAL"
  ip_address_version = "IPV4"
  addresses          = ["203.0.113.0/24"]

  tags = { Name = "${var.name_prefix}partners" }
}

# A regional web ACL, as an allow list: it blocks what no rule allowed.
module "regional" {
  source = "../../"

  name           = "${var.name_prefix}complete"
  scope          = "REGIONAL"
  default_action = "block"

  # Every group with a short name, and one by its name, which asks for a configuration.
  managed_rule_groups = {
    anti_ddos     = {}
    ip_reputation = { rule_actions = { AWSManagedIPDDoSList = "block" } }
    anonymous_ip  = { rule_actions = { HostingProviderIPList = "count" }, unless = { paths = ["/webhooks/*"] } }
    common        = { rule_actions = { NoUserAgent_HEADER = "count" } }
    bad_inputs    = {}
    sql           = { version = "Version_2.7", when = { paths = ["/api/*"] } }
    linux         = {}
    unix          = {}
    windows       = { count_only = true }
    php           = {}
    wordpress     = { when = { paths = ["/blog/*"] } }
    admin         = {}
    bot_control   = {}
    login = { name = "AWSManagedRulesATPRuleSet", config = jsonencode({ AWSManagedRulesATPRuleSet = {
      LoginPath         = "/login"
      RequestInspection = { PayloadType = "JSON", UsernameField = { Identifier = "/username" }, PasswordField = { Identifier = "/password" } }
    } }) }
  }

  exceptions = {
    uploads = { rules = ["SizeRestrictions_BODY", "CrossSiteScripting_BODY"], when = { paths = ["/api/uploads/*", "/api/import"] } }
    posts   = { rules = ["CrossSiteScripting_BODY"], when = { paths = ["/admin/posts/*"], methods = ["POST"] } }
  }

  rate_limits = {
    default = { requests = 5000, window_seconds = 600, unless = { paths = ["/health"] } }
    login = {
      requests       = 100
      window_seconds = 60
      when           = { paths = ["/api/auth/*"], methods = ["POST"] }
      response       = { status_code = 429, body = "Too many requests. Try again in a minute." }
    }
    search = { requests = 200, action = "challenge", when = { paths = ["/search"] } }
  }

  # An allow ends the evaluation, so only what may skip the groups is allowed before them.
  rules = [
    { name = "partners", action = "allow", when = { ip_set_arns = [aws_wafv2_ip_set.partners.arn] }, request_headers = { partner = "yes" } },
    { name = "office", action = "allow", when = { ips = ["198.51.100.0/24", "2001:db8::/48"] } },
    {
      name     = "embargo"
      action   = "block"
      when     = { countries = ["CU", "KP"] }
      response = { status_code = 451, body = "{\"message\":\"Unavailable\"}", content_type = "APPLICATION_JSON" }
    },
    { name = "networks", action = "count", when = { asns = ["64496", "64497"] }, adds_labels = ["hosting"] },
    { name = "hosting-login", action = "captcha", when = { labels = ["hosting"], paths = ["/login"] } },
    { name = "scrapers", action = "challenge", when = { "header:User-Agent" = ["*curl*", "python*"], hosts = ["*.example.com"] } },
    { name = "anonymous-admin", action = "block", when = { paths = ["/admin/*"], labels = ["awswaf:clientip:network:category:"] } },
    { name = "ai-bots", action = "block", after_managed_rules = true, when = { labels = ["awswaf:managed:aws:bot-control:bot:category:ai"] } },
    {
      name                = "big-query"
      action              = "block"
      after_managed_rules = true
      statement = jsonencode({ SizeConstraintStatement = {
        FieldToMatch        = { QueryString = {} }
        ComparisonOperator  = "GT"
        Size                = 4096
        TextTransformations = [{ Priority = 0, Type = "NONE" }]
      } })
    },
    { name = "site", action = "allow", after_managed_rules = true, when = { methods = ["GET", "HEAD", "OPTIONS", "POST"] } },
  ]

  body_inspection_kb = 64
  tokens             = { domains = ["example.com"], captcha_seconds = 600, challenge_seconds = 600 }
  logs               = { retention_in_days = 7, all_requests = true }
  data_protection    = { headers = ["authorization", "cookie", "x-api-key"] }

  tags = { example = "complete" }
}

# A web ACL of CloudFront, which only observes, behind another proxy.
module "cloudfront" {
  source = "../../"

  name  = "${var.name_prefix}complete-cloudfront"
  scope = "CLOUDFRONT"
  mode  = "count"

  exceptions = { uploads = { rules = ["SizeRestrictions_BODY"], when = { paths = ["/api/uploads/*"] } } }

  rules = [
    { name = "admin-from-office", action = "block", when = { paths = ["/admin/*"] }, unless = { ips = ["198.51.100.0/24"] } },
  ]

  client_ip_header   = "CF-Connecting-IP"
  body_inspection_kb = 32
  logs               = { enabled = false }
  data_protection    = { enabled = false }

  tags = { example = "complete" }
}
