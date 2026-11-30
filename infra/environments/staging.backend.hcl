bucket       = "orders-platform-tfstate-111111111111" # created by infra/bootstrap
key          = "live/staging.tfstate"
region       = "eu-west-2"
encrypt      = true
use_lockfile = true # S3-native locking, no DynamoDB table needed
