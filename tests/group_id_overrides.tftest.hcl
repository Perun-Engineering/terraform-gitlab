# Unit tests for group_id_overrides. They use a mock provider and do not call GitLab.

mock_provider "gitlab" {
  # Some arguments take a project or group ID as a number. A random mock ID is not a number.
  mock_resource "gitlab_project" {
    defaults = { id = "1" }
  }
  mock_data "gitlab_project" {
    defaults = { id = "1" }
  }
  mock_resource "gitlab_group" {
    defaults = { id = "1" }
  }
  mock_data "gitlab_group" {
    defaults = { group_id = 7 }
  }
}

variables {
  tier          = "premium"
  gitlab_groups = []
  gitlab_projects = [
    {
      name           = "app"
      namespace      = "new/team"
      default_branch = "main"
      settings = {
        share_groups   = [{ group = "new/reviewers", group_access = "developer" }]
        approval_rules = [{ name = "review", approvals_required = 1, group_names = ["new/reviewers"] }]
        protected_environments = [
          {
            environment          = "production"
            deploy_access_levels = [{ group = "new/reviewers" }]
            approval_rules       = [{ group = "new/reviewers", required_approvals = 1 }]
          },
        ]
        branches = [
          {
            name                 = "main"
            protected            = true
            allowed_to_push      = [{ group = "new/reviewers" }]
            allowed_to_merge     = [{ group = "new/reviewers" }]
            allowed_to_unprotect = [{ group = "new/reviewers" }]
          },
        ]
        protected_tags = [
          { tag = "v*", allowed_to_create = [{ group = "new/reviewers" }] },
        ]
      }
    },
  ]
  group_id_overrides = {
    "new/team"      = 999999901
    "new/reviewers" = 999999902
  }
}

run "overridden_groups_are_not_looked_up" {
  command = plan

  assert {
    condition     = length(data.gitlab_group.referenced) == 0
    error_message = "A group in group_id_overrides must not be looked up in GitLab."
  }
}

run "overridden_group_resolves_everywhere_a_group_is_referenced" {
  command = plan

  assert {
    condition     = gitlab_project.this["new/team/app"].namespace_id == 999999901
    error_message = "An overridden namespace must give the project its namespace_id."
  }

  assert {
    condition     = gitlab_project_share_group.this["new/team-app-new/reviewers"].group_id == 999999902
    error_message = "An overridden group must resolve in share_groups."
  }

  assert {
    condition     = gitlab_project_approval_rule.this["new/team-app-review"].group_ids == toset([999999902])
    error_message = "An overridden group must resolve in approval rule group_names."
  }

  assert {
    condition     = one(gitlab_project_protected_environment.this["new/team-app-production"].deploy_access_levels_attribute[*].group_id) == 999999902
    error_message = "An overridden group must resolve in protected environment deploy access levels."
  }

  assert {
    condition     = one(gitlab_project_protected_environment.this["new/team-app-production"].approval_rules[*].group_id) == 999999902
    error_message = "An overridden group must resolve in protected environment approval rules."
  }

  assert {
    condition = alltrue([
      one(gitlab_branch_protection.ee["new/team-app-main"].allowed_to_push[*].group_id) == 999999902,
      one(gitlab_branch_protection.ee["new/team-app-main"].allowed_to_merge[*].group_id) == 999999902,
      one(gitlab_branch_protection.ee["new/team-app-main"].allowed_to_unprotect[*].group_id) == 999999902,
    ])
    error_message = "An overridden group must resolve in protected branch push, merge and unprotect entries."
  }

  assert {
    condition     = one([for entry in gitlab_tag_protection.this["new/team-app-v*"].allowed_to_create : entry.group_id]) == 999999902
    error_message = "An overridden group must resolve in protected tag allowed_to_create entries."
  }
}

run "without_overrides_groups_are_looked_up" {
  command = plan

  variables {
    group_id_overrides = {}
  }

  assert {
    condition     = keys(data.gitlab_group.referenced) == ["new/reviewers", "new/team"]
    error_message = "Without overrides, every referenced group must be looked up in GitLab."
  }

  assert {
    condition     = gitlab_project_share_group.this["new/team-app-new/reviewers"].group_id == 7
    error_message = "Without overrides, a group must resolve to the ID that the lookup finds."
  }
}

run "null_overrides_act_as_empty" {
  command = plan

  variables {
    group_id_overrides = null
  }

  assert {
    condition     = length(data.gitlab_group.referenced) == 2
    error_message = "A null group_id_overrides must act as an empty map."
  }
}

run "managed_group_wins_over_override" {
  command = plan

  # Make the ID of the managed group known in the plan, so the assert can compare it.
  override_resource {
    target          = gitlab_group.parent_groups["alpha"]
    values          = { id = "1" }
    override_during = plan
  }

  variables {
    gitlab_groups = [{ name = "alpha", settings = {} }]
    gitlab_projects = [
      {
        name      = "app"
        namespace = "alpha"
        settings  = { share_groups = [{ group = "alpha", group_access = "developer" }] }
      },
    ]
    group_id_overrides = {
      "alpha"  = 999999901
      "unused" = 999999903
    }
  }

  assert {
    condition     = gitlab_project_share_group.this["alpha-app-alpha"].group_id == 1
    error_message = "A group that this module manages must win over an override."
  }

  assert {
    condition     = length(data.gitlab_group.referenced) == 0
    error_message = "An override for a group that nothing references must not add a lookup."
  }
}
