# AWS socks5 to ovpn pipeline

A CICD Pipeline for a CloudFormation stack that provides socks5 connections to an AWS VPC which tunnel traffic over OpenVPN connections.

## Setup

1.  From a shell with the aws client installed, create the AMI:

	bash ./install/create-ami.sh 
	#adjust if a different region is desired

2.  Note down the name of the AMI.

3.  In Gitlab, create the repository, with dev and main branches.

4.  In the repository, create a project access token with push privileges.

5.  Create the following variables in the repository

        AMI 					# the name of the ami created above
        AWS_DEFAULT_REGION 		# the region to deploy in
        
        # AWS credentials
        AWS_ACCESS_KEY_ID   
        AWS_SECRET_ACCESS_KEY	
        
        BUCKET_NAME				# can be a random string
        GIT_PUSH_TOKEN			# The token created above
        PROD_IGW_ID 			# the IGW to deploy to
        PROD_RT_ID 				# the routing table to deploy to
        PROD_SUBNET_ID 			# the subnet to deploy to
        PROD_VPC_ID 			# the VPC to deploy to
        PROJECT_NAME 			# the suffix used for the CF stacks
        
        # openvpn credentials
        VPN_USER 
        VPN_PASS

7.  Sync to the new repo:

	git remote add origin <gitlab-repo-url>
	git push -u origin --all

## Usage

Simply push the dev branch to orgin/dev.

## Change VPN provider

In ./bucket/vpn there are enumerated directories.  Edit the conf.conf files to use the new VPN provider's connection details.

## How the pipeline works

When a commit is pushed the dev branch, the pipeline executes in the following order:

1.  The cloudformation YAML is validated.

2.  A test environment is created.

3.  The app stack is deployed to the test enviroment.

4.  Upon success, proxied and unproxied requests are made to ipecho.net, verifying that IPs are different.

5.  The test app stack is destroyed, and the test enviroment is destroyed.

6.  If all successful, dev is merged in to main.

7.  Upon a merge to main, the app stack is deployed to the VPC specified in the variables above.