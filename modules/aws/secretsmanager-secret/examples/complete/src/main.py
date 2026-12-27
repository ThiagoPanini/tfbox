def handler(event, context):
    # Secrets Manager calls the function once for each step. A real one creates the new value, sets it
    # in the service that takes it, tests it and makes it the current one.
    print(event["Step"])
