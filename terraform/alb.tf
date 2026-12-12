resource "aws_lb" "odoo" {
  name                       = "${var.project}-alb"
  load_balancer_type         = "application"
  internal                   = false
  security_groups            = [aws_security_group.alb.id]
  subnets                    = aws_subnet.public[*].id
  drop_invalid_header_fields = true

  tags = { Name = "${var.project}-alb" }
}

resource "aws_lb_target_group" "odoo" {
  name        = "${var.project}-odoo-tg"
  port        = 8069
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "instance"

  # Odoo's own health endpoint: returns 200 only when the app is up.
  health_check {
    path                = "/web/health"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  # Odoo keeps login sessions in files on each node. Without stickiness the ALB would send the
  # next request to the other node, which has no such session, and the user bounces back to the
  # login page. A cookie pins each browser to one node. (Production fix: shared session store.)
  stickiness {
    type            = "lb_cookie"
    enabled         = true
    cookie_duration = 86400
  }

  deregistration_delay = 30

  tags = { Name = "${var.project}-odoo-tg" }
}

resource "aws_lb_target_group_attachment" "odoo" {
  count            = var.odoo_instance_count
  target_group_arn = aws_lb_target_group.odoo.arn
  target_id        = aws_instance.odoo[count.index].id
  port             = 8069
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.odoo.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.odoo.arn
  }
}
