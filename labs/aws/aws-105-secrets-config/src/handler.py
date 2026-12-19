"""Read one SecureString parameter at runtime and report on it without printing it."""

import hashlib
import os

import boto3

ssm = boto3.client("ssm")


def handler(event, context):
    """Fetch the parameter named in the event, or the default from the environment.

    Returns the parameter's name, version, length and a short fingerprint so you can
    confirm which value the function received without the value appearing in logs.
    """
    name = event.get("name", os.environ["PARAMETER_NAME"])
    response = ssm.get_parameter(Name=name, WithDecryption=True)
    value = response["Parameter"]["Value"]
    return {
        "name": name,
        "version": response["Parameter"]["Version"],
        "length": len(value),
        "sha256_prefix": hashlib.sha256(value.encode()).hexdigest()[:8],
    }
