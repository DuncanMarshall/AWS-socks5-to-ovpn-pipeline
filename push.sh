#  Handles pushing for both test and production deployments

# gets the last usable IP in a CIDR
cidr_to_last_usable_ip() {
    cidr="$1"
    IFS=/ read ip mask <<< "$cidr"

    IFS=. read -r i1 i2 i3 i4 <<< "$ip"
    ip_int=$(( (i1 << 24) + (i2 << 16) + (i3 << 8) + i4 ))
    host_bits=$(( 32 - mask ))
    total_hosts=$(( 1 << host_bits ))
    broadcast_ip=$(( ip_int + total_hosts - 1 ))
    last_usable_ip=$(( broadcast_ip - 1 ))

    lu1=$(( (last_usable_ip >> 24) & 255 ))
    lu2=$(( (last_usable_ip >> 16) & 255 ))
    lu3=$(( (last_usable_ip >> 8) & 255 ))
    lu4=$(( last_usable_ip & 255 ))

    printf "%d.%d.%d.%d\n" $lu1 $lu2 $lu3 $lu4
}

#tests if a string is a valid IP
is_valid_ip() {
  local ip=$1
  local IFS=.
  read -r i1 i2 i3 i4 <<< "$ip"
  [[ $i1 =~ ^[0-9]+$ && $i2 =~ ^[0-9]+$ && $i3 =~ ^[0-9]+$ && $i4 =~ ^[0-9]+$ ]] || return 1
  for octet in $i1 $i2 $i3 $i4; do
    ((octet >= 0 && octet <= 255)) || return 1
  done
  return 0
}

# takes down the stacks when a pipeline fails
clean_exit() {

	echo "Exiting cleanly"
	remove_dummy
  remove_stack
	exit $1

}


#deploys to cloudformation
create_stack() {

  echo "Creating App Stack:"


  CIDR=$(aws ec2 describe-subnets --region $REGION --subnet-ids $SUBNET_ID --query 'Subnets[0].CidrBlock' --output text)

  echo "CIDR: $CIDR"


  INSTANCE_IP=$(cidr_to_last_usable_ip $CIDR)


  echo "VPC_ID: $VPC_ID"
  echo "INSTANCE_IP: $INSTANCE_IP"
  echo "IGW_ID: $IGW_ID"
  echo "SUBNET_ID: $SUBNET_ID"
  echo "REGION: $REGION"
  echo "RT_ID: $RT_ID"
  echo "DUMMY_STACK_NAME: $DUMMY_STACK_NAME"
  echo "BUCKET_NAME: $BUCKET_NAME"



  aws cloudformation deploy --stack-name $APP_STACK_NAME --region $REGION \
    --capabilities CAPABILITY_IAM \
    --template-file $APP_TEMPLATE_FILE \
    --parameter-overrides \
    VPCId=$VPC_ID \
    BucketId="${BUCKET_NAME}" \
    RouteTableId=$RT_ID \
    SubnetId=$SUBNET_ID \
    "VpnUser=\"$VPN_USER\"" \
    "VpnPass=\"$VPN_PASS\"" \
    LogGroup=$APP_STACK_NAME \
    Region=$REGION \
    PrivateIpAddress=$INSTANCE_IP \
    SubnetCidrBlock="$CIDR" \
    Production=$IS_PRODUCTION \
    AMI=$AMI
    


  echo "App Stack deployed"

  echo ""


  INSTANCE_ID=$(aws cloudformation list-stack-resources \
    --stack-name "$APP_STACK_NAME" \
    --query "StackResourceSummaries[?ResourceType=='AWS::EC2::Instance'].PhysicalResourceId" \
    --output text)

  echo "INSTANCE_ID: $INSTANCE_ID"

  aws ec2 wait instance-status-ok --instance-ids "$INSTANCE_ID" || clean_exit 1

  echo "Instance fully booted"

  timeout=300  # seconds
  interval=5
  elapsed=0

  while true; do
    status=$(aws ssm describe-instance-information --region $REGION --query "InstanceInformationList[?InstanceId=='${INSTANCE_ID}'].PingStatus" --output text)
    if [ "$status" = "Online" ]; then
      break
    fi
    sleep $interval
    elapsed=$((elapsed + interval))
    if [ $elapsed -ge $timeout ]; then
      echo "Waiting for ssm too long"
      clean_exit 1
    fi
  done

  echo "Instance ssm up"

}

# removes stacks from cloudformation
remove_stack() {

  echo "Removing App Stack"

  aws cloudformation delete-stack --stack-name $APP_STACK_NAME

  echo "App Stack Removed"
  echo ""

}


#creates the test enviroment
create_dummy() {

  echo "Creating dummy vpc"

  aws cloudformation deploy --stack-name $DUMMY_STACK_NAME \
    --template-file $DUMMY_TEMPLATE_FILE \
    --stack-name $DUMMY_STACK_NAME \
    --region $REGION \
    --capabilities CAPABILITY_NAMED_IAM \
    --parameter-overrides \
    BucketId="${BUCKET_NAME}"

  VPC_ID=$(aws cloudformation describe-stacks \
    --stack-name $DUMMY_STACK_NAME \
    --region $REGION \
    --query "Stacks[0].Outputs[?OutputKey=='VpcId'].OutputValue" \
    --output text)

  RT_ID=$(aws cloudformation describe-stacks \
    --stack-name $DUMMY_STACK_NAME \
    --region $REGION \
    --query "Stacks[0].Outputs[?OutputKey=='RouteTableId'].OutputValue" \
    --output text)

  SUBNET_ID=$(aws cloudformation describe-stacks \
    --stack-name $DUMMY_STACK_NAME \
    --region $REGION \
    --query "Stacks[0].Outputs[?OutputKey=='SubnetId'].OutputValue" \
    --output text)


  IGW_ID=$(aws cloudformation describe-stacks \
    --stack-name $DUMMY_STACK_NAME \
    --region $REGION \
    --query "Stacks[0].Outputs[?OutputKey=='IGWId'].OutputValue" \
    --output text)

  echo ""
  echo "Dummy VPC created:"

  echo "VPC_ID: $VPC_ID"
  echo "SUBNET_ID: $SUBNET_ID"
  echo "RT_ID: $RT_ID"
  echo "IGW_ID: $IGW_ID"

  echo ""
}

remove_dummy() {

  echo "Removing Dummy VPC"

  aws cloudformation delete-stack --stack-name $DUMMY_STACK_NAME

  echo "Dummy VPC removed"

  echo ""

}



REGION=$AWS_DEFAULT_REGION
PROJECT_NAME=$PROJECT_NAME
BUCKET_NAME=$BUCKET_NAME
VPN_USER=$VPN_USER
VPN_PASS=$VPN_PASS

DUMMY_STACK_NAME="test-enviroment-$PROJECT_NAME"
APP_TEMPLATE_FILE="app-stack.yaml"
DUMMY_TEMPLATE_FILE="test-enviroment.yaml"
APP_STACK_NAME="app-$PROJECT_NAME"

echo "Ensuring bucket exists"
aws s3api head-bucket --bucket $BUCKET_NAME 2>/dev/null || \
aws s3api create-bucket --bucket $BUCKET_NAME --region $REGION --create-bucket-configuration LocationConstraint=$REGION
aws s3 sync ./bucket s3://$BUCKET_NAME --exact-timestamps --delete

echo ""


if [ "$1" == "true" ]; then # run as production
	APP_STACK_NAME="prod-$APP_STACK_NAME"
  IS_PRODUCTION="true"

	echo "Running in production mode"
	echo ""

  # Get default VPC ID

  if [ "$IS_DEV" == 1 ]; then

    VPC_ID=$(aws ec2 describe-vpcs --filters "Name=isDefault,Values=true" --query "Vpcs[0].VpcId" --output text)
    SUBNET_ID=$(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" --query "Subnets[0].SubnetId" --output text)
    RT_ID=$(aws ec2 describe-route-tables --filters "Name=vpc-id,Values=$VPC_ID" --query "RouteTables[0].RouteTableId" --output text)
    IGW_ID=$(aws ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$VPC_ID" --query "InternetGateways[0].InternetGatewayId" --output text)

  else
    echo "No dev"

    VPC_ID=$PROD_VPC_ID
    SUBNET_ID=$PROD_SUBNET_ID
    RT_ID=$PROD_RT_ID
    IGW_ID=$PROD_IGW_ID

  fi

  # Output variables
  echo "VPC_ID: $VPC_ID"
  echo "SUBNET_ID: $SUBNET_ID"
  echo "RT_ID: $RT_ID"
  echo "IGW_ID: $IGW_ID"

	create_stack

else # run as test

  IS_PRODUCTION="false"
	APP_STACK_NAME="test-$APP_STACK_NAME"
	echo "Running in test mode"

	create_dummy
	create_stack

	sleep 10

	CLEAR_IP=$(aws ssm send-command \
	  --instance-ids $INSTANCE_ID \
	  --document-name "AWS-RunShellScript" \
	  --parameters commands=["curl -s http://ipecho.net/plain && echo"] \
	  --region $REGION \
	  --query "Command.CommandId" \
	  --output text | xargs -I {} aws ssm list-command-invocations \
	    --command-id {} \
	    --details \
	    --region $REGION \
	    --query "CommandInvocations[0].CommandPlugins[0].Output" \
	    --output text)

	echo "CLEAR_IP=$CLEAR_IP"

	SOCKS_IP=$(aws ssm send-command \
	  --instance-ids $INSTANCE_ID \
	  --document-name "AWS-RunShellScript" \
	  --parameters commands=["curl -s --socks5 $INSTANCE_IP:1081 http://ipecho.net/plain && echo"] \
	  --region $REGION \
	  --query "Command.CommandId" \
	  --output text | xargs -I {} aws ssm list-command-invocations \
	    --command-id {} \
	    --details \
	    --region $REGION \
	    --query "CommandInvocations[0].CommandPlugins[0].Output" \
	    --output text)

	echo "SOCKS_IP=$SOCKS_IP"

	if [ "$CLEAR_IP" = "$SOCKS_IP" ]; then
	  echo "Proxy not working, returning fail"
	  clean_exit 1
	fi

	if ! is_valid_ip "$SOCKS_IP" 2>/dev/null; then
	  echo "SOCKS_IP is not a valid ip, returning fail"
	  clean_exit 1
	fi

	echo "Test passed"

	clean_exit 0

fi