run "basic" {
  command = apply

  module {
    source = "./examples/basic"
  }

  assert {
    condition     = startswith(output.queue_name, var.name_prefix)
    error_message = "The queue name must start with the given prefix."
  }
}
