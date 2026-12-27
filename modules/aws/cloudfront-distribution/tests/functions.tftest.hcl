mock_provider "aws" {
  override_during = plan
}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    api  = { http = { host = "api.example.com" } }
  }
  default_behavior = { origin = "site" }
}

run "gives_a_function_to_the_path_that_asks_for_pages_and_none_to_the_others" {
  command = plan

  override_resource {
    target          = aws_cloudfront_function.request["default"]
    override_during = plan
    values          = { arn = "arn:aws:cloudfront::123456789012:function/example-default" }
  }

  variables {
    default_behavior = { origin = "site", pages = "directory" }
    behaviors        = [{ path = "/api/*", origin = "api" }]
  }

  assert {
    condition = (
      join(",", keys(aws_cloudfront_function.request)) == "default" &&
      aws_cloudfront_function.request["default"].name == "example-default" &&
      aws_cloudfront_function.request["default"].runtime == "cloudfront-js-2.0" &&
      aws_cloudfront_function.request["default"].publish &&
      strcontains(aws_cloudfront_function.request["default"].code, "var PAGES = \"directory\";")
    )
    error_message = "The path with pages must have a published function <name>-default, and no other."
  }

  assert {
    condition = [
      for association in aws_cloudfront_distribution.this.default_cache_behavior[0].function_association : "${association.event_type} ${association.function_arn}"
    ] == ["viewer-request arn:aws:cloudfront::123456789012:function/example-default"]
    error_message = "The path must call its function on the request of the visitor."
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior[0].function_association) == 0
    error_message = "A path that asks for nothing must have no function."
  }
}

run "shares_one_function_between_the_paths_that_only_redirect" {
  command = plan

  override_resource {
    target          = aws_cloudfront_function.request["redirects"]
    override_during = plan
    values          = { arn = "arn:aws:cloudfront::123456789012:function/example-redirects" }
  }

  override_resource {
    target          = aws_cloudfront_function.request["docs-61d3"]
    override_during = plan
    values          = { arn = "arn:aws:cloudfront::123456789012:function/example-docs-61d3" }
  }

  variables {
    redirects = { paths = { "/old" = "/new" } }
    behaviors = [
      { path = "/api/*", origin = "api" },
      { path = "/docs/*", origin = "site", pages = "directory" },
    ]
  }

  assert {
    condition = (
      join(",", keys(aws_cloudfront_function.request)) == "docs-61d3,redirects" &&
      aws_cloudfront_function.request["redirects"].name == "example-redirects" &&
      strcontains(aws_cloudfront_function.request["redirects"].code, "var PATHS = {\"/old\":\"/new\"};") &&
      strcontains(aws_cloudfront_function.request["docs-61d3"].code, "var PATHS = {\"/old\":\"/new\"};")
    )
    error_message = "The paths that only redirect must share <name>-redirects, and every function must redirect."
  }

  assert {
    condition = [
      for behavior in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      one([for association in behavior.function_association : association.function_arn])
      ] == [
      "arn:aws:cloudfront::123456789012:function/example-redirects",
      "arn:aws:cloudfront::123456789012:function/example-redirects",
      "arn:aws:cloudfront::123456789012:function/example-docs-61d3",
    ]
    error_message = "Each path must call a function that redirects: the shared one, or its own."
  }
}

run "shares_no_function_when_every_path_has_its_own" {
  command = plan

  variables {
    redirects        = { paths = { "/old" = "/new" } }
    default_behavior = { origin = "site", pages = "directory" }
  }

  assert {
    condition     = join(",", keys(aws_cloudfront_function.request)) == "default"
    error_message = "A function that no path calls must not be created."
  }
}

# pages = "spa" and trailing_slash = "remove" are out of the real apply by exclusion: a path finds its pages one way
# and settles the slash one way, and the site of `complete` is one of directory pages that add the slash. A path with
# "remove" next to it would send the visitor back and forth. AWS takes the same function, and Node proves these values.
run "writes_in_each_function_what_its_path_asks_for" {
  command = plan

  variables {
    default_behavior = { origin = "site", pages = "spa", trailing_slash = "remove" }
    behaviors        = [{ path = "/api/*", origin = "api", strip_prefix = true }]
  }

  assert {
    condition = (
      strcontains(aws_cloudfront_function.request["default"].code, "var PAGES = \"spa\";") &&
      strcontains(aws_cloudfront_function.request["default"].code, "var SLASH = \"remove\";") &&
      strcontains(aws_cloudfront_function.request["default"].code, "var PREFIX = null;") &&
      strcontains(aws_cloudfront_function.request["default"].code, "var PATHS = {};") &&
      aws_cloudfront_function.request["api-88f5"].name == "example-api-88f5" &&
      strcontains(aws_cloudfront_function.request["api-88f5"].code, "var PAGES = null;") &&
      strcontains(aws_cloudfront_function.request["api-88f5"].code, "var SLASH = null;") &&
      strcontains(aws_cloudfront_function.request["api-88f5"].code, "var PREFIX = \"/api\";")
    )
    error_message = "Each function must get the pages, the trailing slash and the prefix of its own path."
  }
}

run "writes_the_pages_of_a_static_export_as_files" {
  command = plan

  variables {
    default_behavior = { origin = "site", pages = "file" }
  }

  assert {
    condition     = strcontains(aws_cloudfront_function.request["default"].code, "var PAGES = \"file\";")
    error_message = "pages = \"file\" must reach the function of the path."
  }
}

run "takes_the_imports_of_the_code_to_the_top_and_gives_the_function_its_store" {
  command = plan

  variables {
    default_behavior = {
      origin = "site"
      viewer_request = {
        code            = "import cf from 'cloudfront';\n\nvar store = cf.kvs();\n\nasync function handler(event) { return event.request; }\n"
        key_value_store = { arn = "arn:aws:cloudfront::123456789012:key-value-store/00000000-0000-0000-0000-000000000000" }
      }
    }
  }

  assert {
    condition = (
      startswith(aws_cloudfront_function.request["default"].code, "import cf from 'cloudfront';\n") &&
      length(regexall("import cf from", aws_cloudfront_function.request["default"].code)) == 1 &&
      strcontains(aws_cloudfront_function.request["default"].code, "var store = cf.kvs();")
    )
    error_message = "The import lines of the caller must be the first of the file, and nowhere else."
  }

  assert {
    condition     = aws_cloudfront_function.request["default"].key_value_store_associations == toset(["arn:aws:cloudfront::123456789012:key-value-store/00000000-0000-0000-0000-000000000000"])
    error_message = "The function must read the key value store that the code names."
  }
}

run "publishes_the_code_of_the_answers_as_it_is" {
  command = plan

  override_resource {
    target          = aws_cloudfront_function.response["downloads-d983"]
    override_during = plan
    values          = { arn = "arn:aws:cloudfront::123456789012:function/example-downloads-d983-response" }
  }

  variables {
    behaviors = [{
      path   = "/downloads/*"
      origin = "site"
      viewer_response = {
        code            = "function handler(event) { return event.response; }"
        key_value_store = { arn = "arn:aws:cloudfront::123456789012:key-value-store/00000000-0000-0000-0000-000000000000" }
      }
    }]
  }

  assert {
    condition = (
      aws_cloudfront_function.response["downloads-d983"].name == "example-downloads-d983-response" &&
      aws_cloudfront_function.response["downloads-d983"].code == "function handler(event) { return event.response; }" &&
      aws_cloudfront_function.response["downloads-d983"].runtime == "cloudfront-js-2.0" &&
      aws_cloudfront_function.response["downloads-d983"].publish &&
      aws_cloudfront_function.response["downloads-d983"].key_value_store_associations == toset(["arn:aws:cloudfront::123456789012:key-value-store/00000000-0000-0000-0000-000000000000"]) &&
      length(aws_cloudfront_function.request) == 0
    )
    error_message = "The code of viewer_response must be published as it is, as <name>-<key>-response."
  }

  assert {
    condition = [
      for association in aws_cloudfront_distribution.this.ordered_cache_behavior[0].function_association : "${association.event_type} ${association.function_arn}"
    ] == ["viewer-response arn:aws:cloudfront::123456789012:function/example-downloads-d983-response"]
    error_message = "The path must call the function on the answer to the visitor."
  }
}

run "takes_the_redirects_and_the_buckets_that_have_pages" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", pages = "directory", strip_prefix = true }]
    redirects = {
      paths = {
        "/old"       = "/new?tab=2"
        "/pricing"   = "/#plans"
        "/help"      = "https://www.example.com/help"
        "/caf%C3%A9" = "/cafe"
      }
    }
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 1
    error_message = "A bucket with pages may lose its prefix."
  }
}

run "refuses_a_function_above_10240_bytes" {
  command = plan

  variables {
    redirects = { paths = { for number in range(250) : "/old/page/number/${number}" => "/new/page/number/${number}" } }
  }

  expect_failures = [aws_cloudfront_function.request]
}

# 5,000 characters of two bytes: under the limit counted in characters, and above it in bytes, as AWS counts.
run "counts_the_size_of_a_function_in_bytes" {
  command = plan

  variables {
    default_behavior = {
      origin         = "site"
      viewer_request = { code = "function handler(event) { return event.request; } // ${replace(format("%05000d", 0), "0", "é")}" }
    }
  }

  expect_failures = [aws_cloudfront_function.request]
}

run "refuses_a_response_function_above_10240_bytes" {
  command = plan

  variables {
    default_behavior = {
      origin          = "site"
      viewer_response = { code = "function handler(event) { return event.response; } // ${format("%011000d", 0)}" }
    }
  }

  expect_failures = [aws_cloudfront_function.response]
}

run "default_behavior_unknown_pages" {
  command = plan

  variables {
    default_behavior = { origin = "site", pages = "folder" }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_pages_of_a_server" {
  command = plan

  variables {
    default_behavior = { origin = "api", pages = "directory" }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_an_unknown_trailing_slash" {
  command = plan

  variables {
    default_behavior = { origin = "site", pages = "directory", trailing_slash = "strip" }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_a_trailing_slash_without_pages" {
  command = plan

  variables {
    default_behavior = { origin = "site", trailing_slash = "add" }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_request_code_without_a_handler" {
  command = plan

  variables {
    default_behavior = { origin = "site", viewer_request = { code = "function main(event) { return event.request; }" } }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_response_code_without_a_handler" {
  command = plan

  variables {
    default_behavior = { origin = "site", viewer_response = { code = "function main(event) { return event.request; }" } }
  }

  expect_failures = [var.default_behavior]
}

run "default_behavior_a_handler_that_is_a_constant" {
  command = plan

  variables {
    default_behavior = { origin = "site", viewer_request = { code = "const handler = async (event) => event.request;" } }
  }

  expect_failures = [var.default_behavior]
}

run "behaviors_a_prefix_with_a_wildcard_in_the_middle" {
  command = plan

  variables {
    behaviors = [{ path = "/*/api/*", origin = "api", strip_prefix = true }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_a_prefix_without_its_wildcard" {
  command = plan

  variables {
    behaviors = [{ path = "/api*", origin = "api", strip_prefix = true }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_a_bucket_without_its_prefix_and_without_pages" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", strip_prefix = true }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_unknown_pages" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", pages = "folder" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_pages_of_a_server" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "api", pages = "directory" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_an_unknown_trailing_slash" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", pages = "directory", trailing_slash = "strip" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_a_trailing_slash_without_pages" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", trailing_slash = "add" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_request_code_without_a_handler" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", viewer_request = { code = "function main(event) { return event.request; }" } }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_response_code_without_a_handler" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", viewer_response = { code = "function main(event) { return event.request; }" } }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_a_handler_that_is_a_named_expression" {
  command = plan

  variables {
    behaviors = [{ path = "/docs/*", origin = "site", viewer_request = { code = "const handler = async function handler(event) { return event.request; };" } }]
  }

  expect_failures = [var.behaviors]
}

# The application is the index.html of the folder of its path, so that its address stays in the path, and not in the one
# that another path caches. The default path, and one that strips its prefix, take the index.html of the origin.
run "takes_every_page_of_a_single_page_application_to_the_index_of_its_folder" {
  command = plan

  variables {
    default_behavior = { origin = "site", pages = "spa" }
    behaviors = [
      { path = "/app/*", origin = "site", pages = "spa" },
      { path = "/admin/*", origin = "site", pages = "spa", strip_prefix = true },
      { path = "/docs/*", origin = "site", pages = "directory" },
    ]
  }

  assert {
    condition = (
      strcontains(aws_cloudfront_function.request["default"].code, "var INDEX = \"/index.html\";") &&
      strcontains(aws_cloudfront_function.request["app-d515"].code, "var INDEX = \"/app/index.html\";") &&
      strcontains(aws_cloudfront_function.request["admin-05cb"].code, "var INDEX = \"/index.html\";") &&
      strcontains(aws_cloudfront_function.request["docs-61d3"].code, "var INDEX = null;")
    )
    error_message = "Only spa has an index: the one of the folder of its path, or the one of the origin."
  }
}

run "behaviors_pages_on_a_path_without_the_wildcard_at_the_end" {
  command = plan

  variables {
    behaviors = [{ path = "/docs*", origin = "site", pages = "directory" }]
  }

  expect_failures = [var.behaviors]
}

# The file of "/" is "/index.html", which another path takes: the root of a bucket is for default_behavior.
run "behaviors_pages_on_the_root_alone" {
  command = plan

  variables {
    behaviors = [{ path = "/", origin = "site", pages = "directory" }]
  }

  expect_failures = [var.behaviors]
}

run "behaviors_a_single_page_application_with_a_wildcard_before_the_end" {
  command = plan

  variables {
    behaviors = [{ path = "/*/app/*", origin = "site", pages = "spa" }]
  }

  expect_failures = [var.behaviors]
}

# "remove" sends "/blog/" to "/blog", which "/blog/*" does not take: a path there that adds the slash sends it back.
run "refuses_a_slash_that_the_default_path_puts_back" {
  command = plan

  variables {
    default_behavior = { origin = "site", pages = "directory", trailing_slash = "add" }
    behaviors        = [{ path = "/blog/*", origin = "site", pages = "directory", trailing_slash = "remove" }]
  }

  expect_failures = [aws_cloudfront_distribution.this]
}

run "refuses_a_slash_that_another_path_puts_back" {
  command = plan

  variables {
    behaviors = [
      { path = "/docs/api/*", origin = "site", pages = "directory", trailing_slash = "remove" },
      { path = "/docs/*", origin = "site", pages = "directory", trailing_slash = "add" },
    ]
  }

  expect_failures = [aws_cloudfront_distribution.this]
}

# CloudFront gives "/blog" to the path of its own, which adds nothing, and not to the default one.
run "takes_remove_where_another_path_takes_the_root" {
  command = plan

  variables {
    default_behavior = { origin = "site", pages = "directory", trailing_slash = "add" }
    behaviors = [
      { path = "/blog", origin = "api" },
      { path = "/blog/*", origin = "site", pages = "directory", trailing_slash = "remove" },
    ]
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 2
    error_message = "remove must be taken when the path that takes the root of its path adds no slash."
  }
}

run "takes_remove_where_the_default_path_does_not_add" {
  command = plan

  variables {
    default_behavior = { origin = "site", pages = "directory", trailing_slash = "remove" }
    behaviors = [
      { path = "/docs/*", origin = "site", pages = "directory", trailing_slash = "remove" },
      { path = "/app/*", origin = "site", pages = "directory", trailing_slash = "add" },
    ]
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 2
    error_message = "add on a path must not be refused for the remove of the default path."
  }
}

# An old address of the list takes "/news" and "/news/" before any rule of the slash, on both paths.
run "takes_remove_where_the_root_is_redirected_elsewhere" {
  command = plan

  variables {
    default_behavior = { origin = "site", pages = "directory", trailing_slash = "add" }
    behaviors        = [{ path = "/news/*", origin = "site", pages = "directory", trailing_slash = "remove" }]
    redirects        = { paths = { "/news" = "https://news.example.com/" } }
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 1
    error_message = "remove must be taken when the root of the path redirects elsewhere."
  }
}
