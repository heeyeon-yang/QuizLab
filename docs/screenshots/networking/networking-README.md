# Networking

QuizLab-vpc is 10.0.0.0/16, split into 2 public and 2 private subnets across ap-southeast-2a and ap-southeast-2b. The layout follows a standard public/private split — anything internet-facing sits in the public subnets, and the database and cache sit in private ones with no direct route out.

## VPC Resource Map

vpc-resource-map.png

The resource map view, showing all 4 subnets, the route tables, and the only two network connections this VPC has: the internet gateway (attached to the public route table only) and the S3 gateway endpoint. There's no NAT Gateway anywhere in this diagram, which is intentional and shows up again below.

## Subnets

subnets-list.png

The subnet list with CIDRs and route table associations. The private subnets have no route to the internet, since there's no NAT Gateway — that's expected here, not a gap. Early on this caused EC2 health checks to fail when instances were placed in a private subnet without any outbound path, which is why the application instances ended up in public subnets instead (see the compute folder for that trade-off).

## S3 Gateway Endpoint

vpc-s3-gateway-endpoint.png

The S3 gateway endpoint, attached to both private route tables. This is the only VPC endpoint in the whole setup. There are no interface endpoints for Bedrock, Secrets Manager, or SQS, since the Lambda functions that call those services run outside the VPC rather than inside it — adding interface endpoints for services nothing in the VPC calls would just be unused cost.

## Security Group Chaining

The security groups chain in one direction: internet, then ALB, then EC2, then RDS/ElastiCache. Nothing skips a hop.

sg-alb-inbound.png

The ALB security group, open on ports 80 and 443 to 0.0.0.0/0. This is the only security group in the entire setup that's open to the public internet — everything past this point is restricted to traffic from the previous security group in the chain.

sg-ec2-inbound.png

The EC2 security group, which only accepts port 80 from the ALB security group. It isn't reachable directly from the internet, only through the load balancer.

sg-rds-inbound.png

The RDS security group, which only accepts port 3306 from the EC2 security group. The database is never exposed to anything outside the application layer.

sg-cache-inbound.png

The ElastiCache security group currently has no inbound rules at all. There used to be a rule allowing a Lambda security group to reach Redis on port 6379, from an earlier plan to run Lambda inside the VPC. That plan didn't go ahead, so both the rule and the security group it referenced were removed. Nothing currently connects to the cache.
