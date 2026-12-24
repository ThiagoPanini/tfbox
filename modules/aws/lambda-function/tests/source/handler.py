from lib.greeting import greeting


def handle(event, context):
    return greeting()
