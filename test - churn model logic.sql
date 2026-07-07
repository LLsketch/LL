with last_hibernation_entry_month as (
    select
        account_id,
        conv_date,
        reporting_month,
        max(case when hibernation_start_of_month_ind = false
                  and hibernation_end_of_month_ind = true
                 then reporting_month end)
            over (partition by account_id, conv_date
                  order by reporting_month
                  rows between unbounded preceding and 1 preceding)
            as last_hibernation_entry_month
    from customer_analytics.account_monthly
    where reporting_month >= '2025-01-01'
      and plan_category_start <> 'freemium'
),

scr_deduped as (
    select
        account_id,
        date_trunc('month', subscription_change_time) as change_month,
        max(subscription_change_time)                 as max_wakeup_time
    from entities.f_subscription_change_reasons
    where sub_change_reason = 'exiting hibernation'
    group by 1, 2
),

last_wakeup_date as (
    select
        am.account_id,
        am.conv_date,
        am.reporting_month,
        max(scr.max_wakeup_time)
            over (partition by am.account_id, am.conv_date
                  order by am.reporting_month
                  rows between unbounded preceding and 1 preceding)
            as last_wakeup_date
    from customer_analytics.account_monthly as am
    left join scr_deduped                  as scr
           on am.account_id = scr.account_id
          and scr.change_month = am.reporting_month
          and scr.max_wakeup_time >= am.conv_date
          and (am.churn_date is null or scr.max_wakeup_time < am.churn_date)
    where am.reporting_month >= '2024-01-01'
      and am.plan_category_start <> 'freemium'
)

select
    am.reporting_month,
    am.account_id,
    am.customer_tenure,
    am.mrr_start,

    -- Plan Category (filter)
    case
        when am.plan_category_start like 'core%'                       then 'core'
        when am.plan_category_start in ('plus','grow','connect','lite') then am.plan_category_start
        when am.plan_category_start in ('loyalty','unlimited')          then 'grandfathered'
    end as plan_category_som,

    -- Billing Frequency (filter)
    case when am.billing_contract_type_start = 'annual_contract_billed_monthly'
         then 'ACBM' else am.billing_frequency_start
    end as billing_frequency_start,

    -- Billing Platform (filter)
    am.billing_platform_start,

    -- User Bucket (filter)
    am.user_bucket_start,

    -- PC Status (filter)
    am.pc_status,

    -- Industry (filters)
    da.industry_category,
    da.industry_provider_type,

    -- Signup Business Size / Stage (filters)
    da.sign_up_business_size_category,
    da.sign_up_business_stage,

    -- Estimated Business Stage (filter)
    case when fm.estimated_business_stage = 'unknown' or fm.estimated_business_stage is null
         then da.sign_up_business_stage
         else fm.estimated_business_stage
    end as estimated_business_stage,

    -- Hibernation flags
    am.hibernation_start_of_month_ind,
    am.hibernation_in_month_ind,
    am.hibernation_end_of_month_ind,

    -- Hibernation lifecycle (for Transferred Churn logic)
    lh.last_hibernation_entry_month,
    lw.last_wakeup_date,

    -- Churn facts
    am.churn_flag,
    am.churn_date,
    case when am.churn_flag then am.churn_mrr end as churn_mrr,
    am.conversion_category_level_1,
    date_trunc('month', am.conv_date)               as conv_month,
    date_diff('month', am.conv_date, am.churn_date) as months_to_churn,

    -- MRR / paying flags
    am.paying_start_of_month_ind,
    am.paying_end_ind,
    am.mrr_end

from customer_analytics.account_monthly        as am
left join last_hibernation_entry_month         as lh on am.account_id = lh.account_id
                                                    and am.conv_date = lh.conv_date
                                                    and am.reporting_month = lh.reporting_month
left join last_wakeup_date                     as lw on am.account_id = lw.account_id
                                                    and am.conv_date = lw.conv_date
                                                    and am.reporting_month = lw.reporting_month
left join entities.d_accounts                  as da on am.account_id = da.account_id
left join metrics.fintech_metrics_monthly      as fm on am.account_id = fm.account_id
                                                    and am.reporting_month = fm.reporting_month_start
where am.reporting_month >= '2024-01-01'
  and am.plan_category_start <> 'freemium'
and churn_flag = 'true'
limit 100