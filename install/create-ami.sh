# Creates the initial AMI to use for running the docker images



STACK_NAME=my-ec2-stack
aws cloudformation create-stack \
  --stack-name $STACK_NAME \
  --template-body file://create-ec2.yaml \
  --capabilities CAPABILITY_NAMED_IAM

aws cloudformation wait stack-create-complete --stack-name $STACK_NAME

INSTANCE_ID=$(aws cloudformation describe-stack-resource \
  --stack-name $STACK_NAME \
  --logical-resource-id MyEC2Instance \
  --query 'StackResourceDetail.PhysicalResourceId' \
  --output text)

echo "Here's the instance ID: " $INSTANCE_ID

aws ec2 wait instance-status-ok --instance-ids $INSTANCE_ID

until aws ec2 get-console-output --instance-id $INSTANCE_ID --query 'Output' --output text | grep -q 'cloud-init.*finished'; do sleep 10; done


echo "Ec2 finished executing userdata"

AMI_ID=$(aws ec2 create-image \
  --instance-id $INSTANCE_ID \
  --name "ami-from-${INSTANCE_ID}-$(date +%Y%m%d%H%M%S)" \
  --query 'ImageId' \
  --output text)

echo "Waiting for AMI to become available: $AMI_ID"
aws ec2 wait image-available --image-ids $AMI_ID

aws cloudformation delete-stack --stack-name $STACK_NAME


echo "stack deleted"


echo "Here is the ami id: " $AMI_ID