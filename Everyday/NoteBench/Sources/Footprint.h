#pragma once
#include <mach/mach.h>
#include <stdint.h>

static inline uint64_t bench_footprint(void) {
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t status = task_info(mach_task_self(), TASK_VM_INFO,
                                     (task_info_t)&vm, &count);
    if (status != KERN_SUCCESS || count < TASK_VM_INFO_REV1_COUNT) return 0;
    return vm.phys_footprint;
}
