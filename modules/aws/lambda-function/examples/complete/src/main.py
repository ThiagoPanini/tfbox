import os

from greeting import greeting


def handler(event, context):
    return greeting(os.environ["GREETED"])
