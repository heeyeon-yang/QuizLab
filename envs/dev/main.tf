locals {
  name = "${var.project}-${var.environment}"
  tags = {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
    Repository  = "github.com/heeyeon-yang/QuizLab"
  }
  repo_root = abspath("${path.root}/../..")
}

# Shared secret CloudFront adds to every origin request; the ALB rejects
# requests without it. Rotate with: terraform apply -replace=random_password.origin_verify
resource "random_password" "origin_verify" {
  length  = 32
  special = false
}

module "network" {
  source              = "../../modules/network"
  name                = local.name
  region              = var.region
  vpc_cidr            = var.vpc_cidr
  interface_endpoints = var.interface_endpoints
}

module "storage" {
  source               = "../../modules/storage"
  name                 = local.name
  cors_allowed_origins = ["https://${module.cdn.domain_name}"]
  force_destroy        = var.environment != "prod"
}

module "compute" {
  source                  = "../../modules/compute"
  name                    = local.name
  vpc_id                  = module.network.vpc_id
  vpc_cidr                = module.network.vpc_cidr
  public_subnet_ids       = module.network.public_subnet_ids
  private_subnet_ids      = module.network.private_subnet_ids
  origin_verify_secret    = random_password.origin_verify.result
  instance_type           = var.instance_type
  min_size                = var.asg_min_size
  max_size                = var.asg_max_size
  desired_capacity        = var.asg_desired_capacity
  app_egress_ports_in_vpc = var.enable_cache ? [3306, 6379] : [3306]
  user_data               = templatefile("${path.module}/templates/user_data.sh.tftpl", {})
  app_policy_json         = data.aws_iam_policy_document.app.json
}

module "data" {
  source                = "../../modules/data"
  name                  = local.name
  vpc_id                = module.network.vpc_id
  private_subnet_ids    = module.network.private_subnet_ids
  app_security_group_id = module.compute.app_security_group_id
  instance_class        = var.db_instance_class
  multi_az              = var.db_multi_az
  deletion_protection   = var.environment == "prod"
  enable_cache          = var.enable_cache
}

module "pipeline" {
  source              = "../../modules/pipeline"
  name                = local.name
  uploads_bucket_name = module.storage.uploads_bucket_name
  uploads_bucket_arn  = module.storage.uploads_bucket_arn
  quizzes_bucket_name = module.storage.quizzes_bucket_name
  quizzes_bucket_arn  = module.storage.quizzes_bucket_arn
  trigger_source_dir  = "${local.repo_root}/app/trigger"
  worker_source_dir   = "${local.repo_root}/app/worker"
  worker_layer_zip    = "${local.repo_root}/.build/worker-layer.zip"
  bedrock_model_id    = var.bedrock_model_id
}

module "cdn" {
  source = "../../modules/cdn"
  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }
  name                 = local.name
  alb_dns_name         = module.compute.alb_dns_name
  origin_verify_secret = random_password.origin_verify.result
  enable_waf           = var.enable_waf
}

module "observability" {
  source                  = "../../modules/observability"
  name                    = local.name
  project_tag             = var.project
  alert_emails            = var.alert_emails
  monthly_budget_usd      = var.monthly_budget_usd
  alb_arn_suffix          = module.compute.alb_arn_suffix
  target_group_arn_suffix = module.compute.target_group_arn_suffix
  asg_name                = module.compute.asg_name
  db_instance_id          = module.data.db_instance_id
  trigger_function_name   = module.pipeline.trigger_function_name
  worker_function_name    = module.pipeline.worker_function_name
  queue_name              = module.pipeline.queue_name
  dlq_name                = module.pipeline.dlq_name
  metrics_namespace       = module.pipeline.metrics_namespace
}

# What the web app on EC2 may do: hand out presigned upload URLs, read
# generated quizzes, and read the DB credentials.
data "aws_iam_policy_document" "app" {
  statement {
    sid       = "PresignedUploads"
    actions   = ["s3:PutObject"]
    resources = ["${module.storage.uploads_bucket_arn}/uploads/*"]
  }
  statement {
    sid       = "ReadQuizzes"
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = [module.storage.quizzes_bucket_arn, "${module.storage.quizzes_bucket_arn}/*"]
  }
  statement {
    sid       = "ReadDbSecret"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [module.data.db_secret_arn]
  }
}
